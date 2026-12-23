import SwiftUI
import MusicDomain
import AVFoundation

// 59 · "Voice to MIDI", out of beta (design 5): three modes — Melody (sing, hum, whistle → notes
// with bends and vibrato), Beatbox (→ a "Beatbox" drum take, with the musician's own sounds) and
// Chords (an instrument → chords with confidence) — takes up to 120 s analysed while they record,
// a live trace and LED meter, key and tempo chips, snapping, "Hear as…", Claude's tidy-up (notes
// only, never the recording) and honest notices instead of a beta label. Everything is analysed
// on the iPhone (group E's DSP, or the Swift fallback); no Apple speech or AI.

private struct VoiceReviewContext {
    let projectID:UUID
    var revision:Int
    let sectionID:UUID
    var sectionName:String
    var sectionStart:Int
    var sectionLength:Int
    var captureBPM:Double
    var scaleRoot:Int
    var minor:Bool
    let plan:VoiceCapturePlan
    var freeTake:Bool{plan.freeTake}
}

struct VoiceToMIDIView:View {
    @Bindable var session:Session
    @AppStorage("studio.pitchSpelling") private var spellingValue=PitchSpelling.automatic.rawValue
    @AppStorage("voice.liveMonitor") private var liveMonitor=false
    private var spelling:PitchSpelling{PitchSpelling(rawValue:spellingValue) ?? .automatic}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var capture=VoiceCaptureController()
    @State private var mode:VoiceMode = .melody
    @State private var free=false
    @State private var countIn=true
    @State private var notes:[NoteEvent]=[]
    @State private var selected:UUID?
    @State private var options=TranscriptionOptions()
    @State private var keyChoice:KeyCandidate?
    @State private var hits:[TranscribedHit]=[]
    @State private var beatQuantize=1
    @State private var chords:[TranscribedChord]=[]
    @State private var draftNotes=false
    @State private var target:UUID?
    @State private var hearAs:String?
    @State private var keepSound=true
    @State private var error:String?
    @State private var applying=false
    @State private var applied=false
    @State private var microphoneLease:UUID?
    @State private var context:VoiceReviewContext?
    @State private var pendingContext:VoiceReviewContext?
    @State private var listenSource:ListenSource = .voice
    @State private var tookFirst=false
    @State private var calibration=BeatboxCalibration.load()
    @State private var showCalibration=false
    @State private var showGuide=false
    @State private var showHearAs=false
    @State private var editExpanded=false
    @State private var snapExpanded=true
    @State private var slowAnalysis=false
    @State private var sungNotes:[NoteEvent]?
    @State private var tidied:VoiceTidyResult?
    @State private var tidyWorking=false
    /// 66 · The kind of data the tidy-up needs before it is first sent (App Store 5.1.2(i)).
    @State private var tidyConsent:ClaudeDataScope?
    /// 66 · The tidy-up on its way, for Stop.
    @State private var tidyTask:Task<Void,Never>?
    @State private var claudePlaying:ABCompare.Side?
    enum ListenSource:Hashable{case voice,midi,beat}

    /// Either the original recording or a MIDI audition is sounding.
    var listening:Bool{capture.originalPlaying || session.harmonyPreview}
    var draftLocked:Bool{applied || applying || capture.isCapturing || capture.state == .analyzing}
    var note:NoteEvent?{notes.first{$0.id==selected}}
    /// UI tests: the build-58 draft fixture (`--screen voice-draft`) or a named one (`--voice-fixture`).
    var synthetic:Bool{let args=ProcessInfo.processInfo.arguments;return args.contains("--uitesting") && (args.contains("voice-draft") || Build59Launch.current.voiceFixture != nil)}
    private var displayContext:VoiceReviewContext?{capture.isCapturing ? pendingContext:context}
    func noteName(_ pitch:Int)->String{MusicalNotation.noteName(pitch,keyRoot:displayContext?.scaleRoot ?? session.project.keyRoot,minor:displayContext?.minor ?? session.project.minor,spelling:spelling)}
    var sectionLength:Int{context?.sectionLength ?? session.section.length}
    var result:VoiceCaptureResult?{capture.result}
    var resultMode:VoiceMode{result?.transcription.mode ?? mode}
    /// The "No notes found" notice carries its own "Record again" (`voice.retry`); the main record
    /// button hides meanwhile, so there are never two buttons with the same name.
    var retryShown:Bool {
        guard let result else{return false}
        let issues=result.transcription.issues
        return issues.contains(.nothing) && result.transcription.mode == .melody && !issues.contains(.short)
    }
    var stale:Bool{guard let context else{return false};return context.projectID != session.project.id || context.revision != session.project.revision || !session.project.sections.contains{$0.id==context.sectionID && $0.start==context.sectionStart && $0.length==context.sectionLength}}

    var body:some View {lifecycle(screen)}

    private var screen:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    setup
                    recordingStatus
                    if let result{resultView(result).disabled(capture.isCapturing || capture.state == .analyzing)}
                    if let error=capture.error{Text(LocalizedStringKey(error)).font(.callout).foregroundStyle(Color.record)}
                    if let error{Text(LocalizedStringKey(error)).font(.callout).foregroundStyle(Color.record)}
                }.padding(18)
            }
            .accessibilityIdentifier("voice.review-scroll").background(Color.ink)
            .navigationTitle("Voice to MIDI").navigationBarTitleDisplayMode(.inline)
            .toolbar{toolbar}
            .safeAreaBar(edge:.bottom){bottomBar}
            .navigationDestination(isPresented:$showCalibration){calibrationScreen}
            .navigationDestination(isPresented:$showHearAs){hearAsBrowser}
        }
        .tint(.record).interactiveDismissDisabled(applying)
        .sheet(isPresented:$showGuide){VoiceGuideSheet{BeatboxCalibration.reset();calibration=nil}}
    }

    @ToolbarContentBuilder private var toolbar:some ToolbarContent {
        ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}.disabled(applying)}
        ToolbarItem(placement:.primaryAction){
            Button{showGuide=true}label:{Image(systemName:"questionmark.circle").frame(width:44,height:44)}
                .accessibilityLabel("Recording guide").accessibilityIdentifier("voice.guide")
        }
    }

    private var calibrationScreen:some View {
        VoiceCalibrationView(session:session,capture:capture){taught in
            if let taught{calibration=taught;if let result,result.transcription.mode == .beatbox{capture.reanalyze(mode:.beatbox,calibration:taught)}}
            showCalibration=false
        }
    }
}

// MARK: - Before recording (design 5.2)

extension VoiceToMIDIView {
    var setup:some View {
        VStack(alignment:.leading,spacing:14){
            modePicker
            if !tookFirst && result == nil{ArtPlate(asset:"voice-"+mode.rawValue,height:120).accessibilityHidden(true)}
            Text(LocalizedStringKey(Self.calloutKey(mode))).font(.callout).foregroundStyle(Color.studioText).fixedSize(horizontal:false,vertical:true)
            whereRow
            Label{Text(LocalizedStringKey(Self.accuracyKey(mode))).fixedSize(horizontal:false,vertical:true)}icon:{Image(systemName:"info.circle")}
                .font(.caption).foregroundStyle(Color.muted).accessibilityElement(children:.combine).accessibilityIdentifier("voice.accuracy")
            if mode == .melody{liveMonitorRow}
            if mode == .beatbox{mySoundsRow}
            if !capture.isCapturing && capture.state != .analyzing && !applied && !retryShown {
                Toggle("One-bar count-in",isOn:$countIn).disabled(applying).frame(minHeight:44).accessibilityIdentifier("voice.count-in")
                Button{record()}label:{Label(LocalizedStringKey(Self.recordKey(mode,again:result != nil)),systemImage:"record.circle")}
                    .buttonStyle(StudioActionStyle(color:.record)).disabled(applying).accessibilityIdentifier("voice.record")
            }
        }
    }

    @ViewBuilder var modePicker:some View {
        if typeSize.isAccessibilitySize {
            Picker("Voice mode",selection:$mode){ForEach(VoiceMode.allCases){value in Text(LocalizedStringKey(value.titleKey)).tag(value)}}
                .pickerStyle(.menu).accessibilityIdentifier("voice.mode").disabled(draftLocked)
        }else {
            StudioSegments(title:"Voice mode",selection:$mode,options:VoiceMode.allCases.map{($0,LocalizedStringKey($0.titleKey))},identifier:"voice.mode").disabled(draftLocked)
        }
    }

    static func calloutKey(_ mode:VoiceMode)->String {
        switch mode {
        case .melody:"Sing, hum or whistle. You get a melody with bends and vibrato."
        case .beatbox:"“Boom” is the kick, “ka” the snare, “ts” the hat. You get a beat on the drum track."
        case .chords:"Play guitar or piano into the mic. You get chords on the chord track."
        }
    }
    static func accuracyKey(_ mode:VoiceMode)->String {
        switch mode {
        case .melody:"Works best with one voice, headphones and little echo. Notes I'm unsure of are marked; check them before adding."
        case .beatbox:"I tell kick, snare and hats apart. Teach me your sounds for better results."
        case .chords:"Works best with guitar or piano chords at a steady tempo. Each chord shows how sure I am."
        }
    }
    static func recordKey(_ mode:VoiceMode,again:Bool)->String {
        if again{return "Record again"}
        switch mode {
        case .melody:return "Record melody"
        case .beatbox:return "Record beat"
        case .chords:return "Record chords"
        }
    }

    /// "Chorus · bars 9–16 · up to 120 s · 92 BPM", or a free take; the menu chooses.
    var whereRow:some View {
        let section=displayContext.flatMap{c in session.project.sections.first(where:{candidate in candidate.id==c.sectionID})} ?? session.section
        let seconds=VoiceCapturePlan.partSeconds(project:session.project,sectionID:section.id)
        let firstBar=section.start/barTicks+1,lastBar=(section.start+section.length)/barTicks
        let part=String(format:NSLocalizedString("%@ · bars %lld–%lld · up to %lld s · %lld BPM",comment:"Voice take place"),section.name,firstBar,lastBar,Int(seconds.rounded(.down)),Int(session.project.bpm.rounded()))
        let freeText=String(format:NSLocalizedString("Free, no beat · up to %lld s",comment:"Voice take place"),Int(VoiceTake.maximumSeconds))
        return VStack(alignment:.leading,spacing:4){
            Menu {
                Button("Selected part"){free=false}
                Button("Free, no beat"){free=true}
            }label:{
                HStack{Text(verbatim:free ? freeText:part).font(.subheadline.weight(.medium)).foregroundStyle(Color.studioText).multilineTextAlignment(.leading);Spacer();Image(systemName:"chevron.up.chevron.down").foregroundStyle(Color.muted).accessibilityHidden(true)}
                    .frame(minHeight:44).contentShape(Rectangle())
            }
            .disabled(draftLocked).accessibilityIdentifier("voice.where")
            if !free && seconds<VoiceTake.maximumSeconds {
                Text(verbatim:String(format:NSLocalizedString("to the end of the part · %lld s",comment:"Voice take limit"),Int(seconds.rounded(.down)))).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    /// "Hear the instrument while I sing" (design 5.3): wired headphones only; hidden when the
    /// device check fails.
    @ViewBuilder var liveMonitorRow:some View {
        let availability=VoiceLiveAvailability.current(session.audio)
        if availability != .unsupported {
            VStack(alignment:.leading,spacing:6){
                HStack{
                    Toggle("Hear the instrument while I sing",isOn:$liveMonitor).disabled(availability != .ready || liveTrack == nil || draftLocked)
                        .accessibilityIdentifier("voice.live-monitor")
                    if let track=liveTrack {
                        Text(verbatim:track.displayName+" ›").font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                            .accessibilityIdentifier("voice.live-monitor.instrument")
                    }
                }
                Text("Wired headphones only · about 50 ms behind; best for sustained sounds").font(.caption).foregroundStyle(Color.muted)
                if availability == .bluetooth{Text("Bluetooth lags 150–250 ms. Plug in wired headphones.").font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("voice.live-monitor.hint")}
                if availability == .speaker{Text("Put on wired headphones so the mic doesn't hear the instrument.").font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("voice.live-monitor.hint")}
                if liveMonitor && availability == .ready{Text("The take is still analysed in full after you stop; the live sound is only for your ears.").font(.caption).foregroundStyle(Color.muted)}
            }
        }
    }

    /// The melodic track the live monitor plays: the destination, else the first melody track.
    var liveTrack:Track?{
        if let target,let track=session.project.tracks.first(where:{$0.id==target}){return track}
        return session.project.tracks.first{$0.role == .melody}
    }

    @ViewBuilder var mySoundsRow:some View {
        if calibration != nil {
            HStack{
                Text("My sounds: set up").font(.subheadline)
                Spacer()
                Button("Set up again"){showCalibration=true}.frame(minHeight:44).disabled(draftLocked).accessibilityIdentifier("voice.beatbox.calibrate")
            }
        }else {
            Button{showCalibration=true}label:{Label("Teach me your sounds · 30 s",systemImage:"waveform.badge.plus").frame(maxWidth:.infinity,minHeight:44)}
                .buttonStyle(StudioQuietButtonStyle()).disabled(draftLocked).accessibilityIdentifier("voice.beatbox.calibrate")
        }
    }
}

// MARK: - Recording (design 5.4)

extension VoiceToMIDIView {
    @ViewBuilder var recordingStatus:some View {
        switch capture.state {
        case .preparing:ProgressView("Preparing microphone…").tint(.record)
        case .waiting:
            HStack{ProgressView().tint(.record);Text("Waiting for the recording start…");Spacer();LiveReading({capture.waitingSeconds}){seconds in Text(String(format:NSLocalizedString("%.1f s",comment:"Countdown seconds"),seconds)).monospacedDigit()}}
                .font(.callout).accessibilityIdentifier("voice.waiting")
        case .countIn:countdown
        case .recording:VoiceRecordingPanel(mode:mode,capture:capture)
        case .interrupted:interruptedNotice
        case .analyzing:
            if slowAnalysis{LoadingSkeleton(caption:"Collecting notes…")}
        default:EmptyView()
        }
    }

    var countdown:some View {
        VStack(spacing:8){
            Text(verbatim:String(capture.remaining)).font(.system(size:64,weight:.medium,design:.monospaced)).foregroundStyle(Color.record)
                .contentTransition(.numericText(countsDown:true)).animation(Luz.Motion.snap,value:capture.remaining)
            HStack(spacing:8){ForEach(0..<4,id:\.self){beat in Circle().fill(beat<4-capture.remaining+1 ? Color.record:Color.raised).frame(width:8,height:8)}}.accessibilityHidden(true)
        }
        .frame(maxWidth:.infinity).accessibilityElement(children:.combine).accessibilityIdentifier("voice.countdown")
    }

    static func clock(_ seconds:Double)->String {
        let whole=max(0,Int(seconds.rounded(.down)))
        return String(format:"%d:%02d",whole/60,whole%60)
    }

    var interruptedNotice:some View {
        LuzNotice(kind:.caution,text:LocalizedStringKey(String(format:NSLocalizedString("Recording was interrupted. %@ was kept; analyse it?",comment:"Voice"),Self.clock(capture.keptSeconds))),
                  actions:[("Analyse",{capture.analyzeInterrupted()}),("Record anew",{capture.dropInterrupted();record()})])
            .accessibilityIdentifier("voice.notice.interrupted")
    }
}

/// 84: the time, the level and the live trace move many times a second; the screen with its menus stays as it is while they do.
private struct VoiceRecordingPanel:View {
    let mode:VoiceMode
    let capture:VoiceCaptureController

    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Image(systemName:"record.circle.fill").foregroundStyle(Color.record).symbolEffect(.pulse,isActive:true).accessibilityHidden(true)
                Text(verbatim:VoiceToMIDIView.clock(capture.elapsed)+" / "+VoiceToMIDIView.clock(capture.plannedDuration)).font(.title2.monospaced()).accessibilityIdentifier("voice.elapsed")
                Spacer()
            }
            LuzLevelMeter(level:capture.trace.level,hint:capture.trace.hint).accessibilityIdentifier("voice.level")
            Text(LocalizedStringKey(hint)).font(.caption).foregroundStyle(capture.trace.hint == .good ? Color.muted:Color.studioText)
            VoiceLiveTraceView(mode:mode,snapshot:capture.trace).accessibilityIdentifier("voice.live")
            Button{capture.stop()}label:{Label("Stop",systemImage:"stop.fill")}.buttonStyle(StudioActionStyle(color:.record)).accessibilityIdentifier("voice.stop")
        }
    }

    private var hint:String {
        let left=capture.plannedDuration-capture.elapsed
        if capture.trace.hint == .good,left<=10,left>0{return "10 s left"}
        return LuzLevelMeter.hintKey(capture.trace.hint)
    }
}

// MARK: - Results (design 5.5–5.8)

extension VoiceToMIDIView {
    @ViewBuilder func resultView(_ result:VoiceCaptureResult)->some View {
        VStack(alignment:.leading,spacing:16){
            notices(result)
            switch result.transcription.mode {
            case .melody:melodyResult(result)
            case .beatbox:beatboxResult(result)
            case .chords:chordsResult(result)
            }
            if stale && !applied {
                Text("The project changed. Review this melody against the current project before applying.").font(.callout).foregroundStyle(Color.studioText)
                Button("Review against current project"){rebase()}.frame(minHeight:48).disabled(applying || capture.isCapturing || capture.state == .analyzing).accessibilityIdentifier("voice.rebase")
            }
            fixtureReadouts(result)
            if applied {
                Text("Notes applied. Save needs attention.").font(.callout).foregroundStyle(Color.studioText)
                Button("Retry save"){Task{await session.save();if session.saveError==nil{dismiss()}else{error=session.saveError}}}.frame(minHeight:48)
            }
        }
    }

    /// Honest notices instead of a beta label (design 5.8).
    @ViewBuilder func notices(_ result:VoiceCaptureResult)->some View {
        let issues=result.transcription.issues,kind=result.transcription.mode
        if issues.contains(.short){LuzNotice(kind:.caution,text:"Too short: sing at least one phrase.").accessibilityIdentifier("voice.notice.short")}
        if issues.contains(.nothing) && kind == .melody && !issues.contains(.short) {
            // One "Record again" (`voice.retry`): the empty state keeps only "Listen to the take", so
            // VoiceOver and UI tests never meet two buttons with the same name, and the bar's
            // "Add melody" stays the screen's one lime action.
            LuzEmptyState(symbol:"waveform",title:"No notes found",detail:"Listen to the take: if it's silence or noise, record again closer to the mic.",
                          secondary:("Listen to the take",{original()}),art:"empty-voice")
                .accessibilityElement(children:.contain).accessibilityIdentifier("voice.notice.nothing")
            Button("Record again"){record()}.buttonStyle(StudioActionStyle(prominent:false)).frame(minHeight:44).accessibilityIdentifier("voice.retry")
        }
        if issues.contains(.nothing) && kind == .beatbox{LuzNotice(kind:.caution,text:"No hits found. Make the sounds sharper and closer to the mic.").accessibilityIdentifier("voice.notice.nothing")}
        if issues.contains(.monophonic){LuzNotice(kind:.caution,text:"No chords found; it sounds like one note at a time. Try Melody.",actions:[("Switch",{mode = .melody})]).accessibilityIdentifier("voice.notice.monophonic")}
        if issues.contains(.nothing) && kind == .chords && !issues.contains(.monophonic){LuzNotice(kind:.caution,text:"No notes found").accessibilityIdentifier("voice.notice.nothing")}
        if issues.contains(.noisy) {
            LuzNotice(kind:.caution,text:LocalizedStringKey(String(format:NSLocalizedString("A lot of noise: %lld notes are unsure. Check them or record somewhere quieter.",comment:"Voice"),result.transcription.unsureCount)))
                .accessibilityIdentifier("voice.notice.noisy")
        }
        if issues.contains(.quiet) && !issues.contains(.nothing){LuzNotice(kind:.caution,text:"The take is very quiet; some notes may be missing.").accessibilityIdentifier("voice.notice.quiet")}
        if issues.contains(.clipped){LuzNotice(kind:.caution,text:"The take is distorted; next time move a little away from the mic.").accessibilityIdentifier("voice.notice.clipped")}
        if issues.contains(.confused){LuzNotice(kind:.caution,text:"Kick and snare sound alike; set up your sounds again.",actions:[("Set up",{showCalibration=true})]).accessibilityIdentifier("voice.notice.confused")}
        if kind == .chords && bleedRisk{LuzNotice(kind:.caution,text:"The beat from the speaker masks the chords; put on headphones.").accessibilityIdentifier("voice.notice.bleed")}
        if result.record.duration>=VoiceTake.maximumSeconds-0.5{LuzNotice(kind:.info,text:"120 s limit reached; recording stopped")}
    }

    /// Chords recorded over the beat through the speaker: the beat leaks into the microphone.
    var bleedRisk:Bool {
        guard let context,!context.freeTake,let result,result.transcription.chords.contains(where:\.isUnsure) else{return false}
        return AudioRouteAdvice.kind(portTypes:session.audio.outputPortTypes) == .speaker
    }

    @ViewBuilder func fixtureReadouts(_ result:VoiceCaptureResult)->some View {
        #if DEBUG
        if synthetic && (ProcessInfo.processInfo.arguments.contains("--voice-review-fixture") || Build59Launch.current.voiceFixture != nil) {
            if ProcessInfo.processInfo.arguments.contains("--voice-review-fixture") {
                Button{if !session.audio.playing{session.audio.play()};session.mixerEdit{$0.master=max(-60,$0.master-1)};session.mixerGesture=false}label:{Text(verbatim:"Change fixture mix")}.frame(minHeight:48).accessibilityIdentifier("voice.fixture-edit").disabled(draftLocked)
            }
            Text(verbatim:session.audio.playing ? "PLAYING":"STOPPED").accessibilityIdentifier("voice.fixture-transport")
            Text(verbatim:session.harmonyPreview ? "PREVIEW":"ORIGINAL").accessibilityIdentifier("voice.fixture-preview")
            Text(verbatim:String(note?.pitch ?? -1)).accessibilityIdentifier("voice.fixture-pitch")
            Text(verbatim:String(Int(session.project.bpm.rounded()))).accessibilityIdentifier("voice.fixture-bpm")
            Text(verbatim:result.record.sha256).font(.caption).accessibilityIdentifier("voice.fixture-source")
        }
        #endif
    }
}

// MARK: - Melody result (design 5.5)

extension VoiceToMIDIView {
    func melodyResult(_ result:VoiceCaptureResult)->some View {
        VStack(alignment:.leading,spacing:16){
            HStack{
                Text("\(notes.count) notes").font(.headline).accessibilityIdentifier("voice.note-count")
                Spacer()
                Text(verbatim:String(format:NSLocalizedString("%lld unsure",comment:"Voice"),notes.filter{($0.confidence ?? 1)<TranscribedNote.uncertainBelow}.count))
                    .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("voice.uncertain-count")
            }
            chipsRow(result)
            if !notes.isEmpty {
                VoiceMiniRoll(notes:notes,length:rollLength,bpm:session.project.bpm,selected:Binding(get:{selected},set:{selected=$0;editExpanded=true}),name:noteName,enabled:!draftLocked)
            }
            snapPanel
            hearAsPanel
            // 60 · "Words under the notes" (design §6.2, group H): the part's syllables on the notes.
            VoiceWordsToggle(lyrics:session.project.sections.first{$0.id==context?.sectionID}?.lyrics,notes:$notes,bpm:session.project.bpm).disabled(draftLocked)
            rangeWarning
            listenPanel
            claudePanel
            DisclosureGroup(isExpanded:$editExpanded){if !notes.isEmpty{eventEditor}}label:{Text("Edit a note").frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}.disabled(draftLocked)
            destinationPicker
            Text("One Undo brings the previous music back. The voice recording stays in the project.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    var rollLength:Int{max(barTicks,(notes.map{$0.tick+$0.duration}.max() ?? 0),context?.freeTake == true ? 0:sectionLength)}

    var destinationPicker:some View {
        VStack(alignment:.leading,spacing:6){
            LabeledContent("Destination") {
                Picker("Destination",selection:$target){Text("New melody track").tag(nil as UUID?);ForEach(session.project.tracks.filter{$0.role == .melody}){t in Text(t.displayName).tag(Optional(t.id))}}
                    .pickerStyle(.menu).labelsHidden().disabled(draftLocked).accessibilityIdentifier("voice.destination")
            }
            if target != nil{Text("Melody notes in the selected section will be replaced. Other sections stay as written.").font(.caption).foregroundStyle(Color.studioText)}
        }
    }

    /// Key and tempo chips (44 pt matte capsules with a menu).
    func chipsRow(_ result:VoiceCaptureResult)->some View {
        HStack(spacing:8){keyChip(result);tempoChip(result);Spacer(minLength:0)}
    }

    var songHasChords:Bool{session.project.patterns.contains{!$0.chords.isEmpty}}

    func keyChip(_ result:VoiceCaptureResult)->some View {
        let song=session.project.scaleName
        let follows=songHasChords || session.project.scale != nil
        let label=follows ? song+" · "+NSLocalizedString("from the song",comment:"Voice key"):(keyChoice ?? result.transcription.keys.first)?.name ?? song
        return Menu {
            SwiftUI.Section("Sounds like"){
                ForEach(Array(result.transcription.keys.prefix(3).enumerated()),id:\.element.id){index,key in
                    Button(index==0 ? String(format:NSLocalizedString("%@ — most likely",comment:"Voice key"),key.name):key.name){keyChoice=key;resetNotes()}
                }
            }
            Button(String(format:NSLocalizedString("As in the song: %@",comment:"Voice key"),song)){keyChoice=nil;resetNotes()}
            if !songHasChords,let key=keyChoice ?? result.transcription.keys.first {
                Button("Make it the song key"){adoptKey(key)}.accessibilityIdentifier("voice.key.use")
            }
        }label:{chipLabel(label)}
        .disabled(draftLocked).accessibilityIdentifier("voice.key")
    }

    func tempoChip(_ result:VoiceCaptureResult)->some View {
        let song=Int(session.project.bpm.rounded())
        let locked = !(context?.freeTake ?? false)
        let estimate=result.transcription.tempo?.songBPM
        let matches=estimate.map{abs($0-song)<=1} ?? true
        let label=locked || matches ? String(format:NSLocalizedString("%lld BPM · as in the song",comment:"Voice tempo"),song):String(format:NSLocalizedString("≈ %lld BPM",comment:"Voice tempo"),estimate ?? song)
        return Menu {
            if let estimate {
                Button("Make it the song tempo"){adoptTempo(Double(estimate))}.accessibilityIdentifier("voice.tempo.use")
                if estimate*2<=240{Button(String(format:NSLocalizedString("Twice as fast · %lld",comment:"Voice tempo"),estimate*2)){adoptTempo(Double(estimate*2))}}
                if estimate/2>=40{Button(String(format:NSLocalizedString("Half as fast · %lld",comment:"Voice tempo"),estimate/2)){adoptTempo(Double(estimate/2))}}
            }
        }label:{chipLabel(label)}
        .disabled(locked || estimate == nil || draftLocked).accessibilityIdentifier("voice.tempo")
    }

    func chipLabel(_ text:String)->some View {
        HStack(spacing:6){Text(verbatim:text).lineLimit(1);Image(systemName:"chevron.down").font(.caption).accessibilityHidden(true)}
            .font(.subheadline).foregroundStyle(Color.studioText).padding(.horizontal,14).frame(minHeight:44)
            .background(Color.raised,in:Capsule())
    }

    /// Snapping (design 5.5 item 4), open by default.
    var snapPanel:some View {
        DisclosureGroup(isExpanded:$snapExpanded){
            VStack(alignment:.leading,spacing:12){
                LabeledContent("Rhythm") {
                    Picker("Rhythm",selection:$options.rhythm){
                        Text("As sung").tag(RhythmSnap.asSung);Text("Soft 50%").tag(RhythmSnap.soft);Text(verbatim:"1/16").tag(RhythmSnap.sixteenth)
                        Text(verbatim:"1/8").tag(RhythmSnap.eighth);Text("1/8 triplet").tag(RhythmSnap.eighthTriplet);Text("Song swing").tag(RhythmSnap.songSwing)
                    }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("voice.snap.rhythm")
                }
                StudioSegments(title:"Pitch",selection:$options.pitch,options:[(.semitone,"Semitones"),(.scale,"Scale"),(.chordTones,"Chord tones")],identifier:"voice.snap.pitch")
                if options.pitch == .chordTones && !partHasChords{Text("No chords in this part").font(.caption).foregroundStyle(Color.muted)}
                StudioSegments(title:"Expression",selection:$options.expression,options:[(.bendsAndVibrato,"Bends & vibrato"),(.vibratoOnly,"Vibrato only"),(.flat,"voice.expression.flat")],identifier:"voice.snap.expression")
                if let name=nonBendingInstrument{Text(verbatim:String(format:NSLocalizedString("%@ doesn't bend notes: the bends are kept but won't sound.",comment:"Voice"),name)).font(.caption).foregroundStyle(Color.muted)}
                HStack{Text("Timing offset");Slider(value:$options.offsetSeconds,in:-0.25...0.25,step:0.005);Text(verbatim:"\(Int(options.offsetSeconds*1000)) ms").font(.caption.monospaced()).frame(width:56)}
                    .accessibilityElement(children:.contain).accessibilityIdentifier("voice.offset")
                Button("Rebuild notes from source"){resetNotes()}.frame(minHeight:44)
                Text("Rebuilding replaces manual note corrections. The original recording stays available.").font(.caption).foregroundStyle(Color.muted)
            }.padding(.top,12)
        }label:{Text("Snapping").frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}
        .disabled(draftLocked)
        .accessibilityIdentifier("voice.snap")
        .onChange(of:options){_,_ in resetNotes()}
    }

    var partHasChords:Bool {
        guard let context else{return false}
        let low=context.sectionStart+context.plan.offsetTicks,high=min(session.project.length,context.sectionStart+context.sectionLength)
        return high>low && !VoiceNotes.chords(session.project,range:low..<high).isEmpty
    }

    /// The instrument that will play the notes, when it does not bend.
    var nonBendingInstrument:String? {
        let id=hearAs ?? liveTrack.flatMap{track in target == nil ? nil:track.studioSound}
        guard let entry=InstrumentCatalog.entry(id),entry.bendPolicy == .none else{return nil}
        return VoiceInstrumentName.of(entry)
    }
}

// MARK: - Hear as…, range, listening and Claude

extension VoiceToMIDIView {
    /// Up to six instruments that follow bends and vibrato, then "More…".
    var hearAsChoices:[InstrumentEntry] {
        let melodic=InstrumentCatalog.all.filter{$0.roles.contains(.melody) && !$0.isKit && $0.bendPolicy != .none}
        let preferred=["sax","violin","flute","cello","trumpet","choir"]
        var chosen=preferred.compactMap{word in melodic.first(where:{entry in entry.id.contains(word)})}
        for entry in melodic where chosen.count<6 && !chosen.contains(where:{$0.id==entry.id}){chosen.append(entry)}
        if let hearAs,let entry=InstrumentCatalog.entry(hearAs),!chosen.contains(where:{$0.id==hearAs}){chosen.append(entry)}
        return chosen
    }

    var hearAsPanel:some View {
        VStack(alignment:.leading,spacing:10){
            SmallHeading(text:"Hear as…")
            ChipFlow(spacing:8){
                ForEach(hearAsChoices){entry in hearAsChip(entry)}
                Button{showHearAs=true}label:{Text("More…").font(.subheadline).padding(.horizontal,14).frame(minHeight:44).background(Color.raised,in:Capsule())}
                    .buttonStyle(.plain).disabled(draftLocked).accessibilityIdentifier("voice.hear-as.more")
            }
            if let line=tierLine{Text(verbatim:line).font(.caption).foregroundStyle(Color.muted)}
            if hearAs != nil{Toggle("Use this sound on the track",isOn:$keepSound).frame(minHeight:44).accessibilityIdentifier("voice.hear-as.keep")}
        }
        .accessibilityElement(children:.contain).accessibilityIdentifier("voice.hear-as")
    }

    func hearAsChip(_ entry:InstrumentEntry)->some View {
        let on=hearAs==entry.id
        return Button{chooseHearAs(entry.id)}label:{
            HStack(spacing:6){
                if let cover=InstrumentCover.asset(for:entry.id){Image(cover).resizable().frame(width:24,height:24).clipShape(Circle()).accessibilityHidden(true)}
                Text(verbatim:VoiceInstrumentName.of(entry)).font(.subheadline)
                if on{Image(systemName:"checkmark").font(.caption).accessibilityHidden(true)}
            }
            .foregroundStyle(Color.studioText).padding(.horizontal,12).frame(minHeight:44)
            .background(Color.raised,in:Capsule())
            .overlay{Capsule().strokeBorder(on ? Color.mint:Color.clear,lineWidth:1.5)}
        }
        .buttonStyle(.plain).disabled(draftLocked)
        .accessibilityAddTraits(on ? .isSelected:[])
        .accessibilityIdentifier("voice.hear-as."+entry.id)
    }

    /// "More…": group D's instrument browser in pick mode; "Hear it this way" plays the melody on
    /// the chosen instrument and comes back here.
    var hearAsBrowser:some View {
        InstrumentBrowser(session:session,mode:.pick,onPick:{id in pickHearAs(id)},onFinish:{showHearAs=false})
    }

    /// "Violin · light version · the full one sounds richer (900 MB)" while the light version plays
    /// and a full pack exists: the pack manager's real state (through the instrument library), so
    /// the line goes once the pack is installed. The size is the pack's download.
    var tierLine:String? {
        let library=InstrumentLibrary.shared
        guard let hearAs,let entry=InstrumentCatalog.entry(hearAs),let pack=entry.full,
              InstrumentResolver.resolve(hearAs,availability:library.availability,memory:InstrumentBankCache.shared.memory)?.tier == .core else{return nil}
        let size=ByteCountFormatter.string(fromByteCount:library.downloadBytes(pack.packID) ?? pack.installBytes,countStyle:.file)
        return String(format:NSLocalizedString("%@ · light version · the full one sounds richer (%@)",comment:"Voice tier"),VoiceInstrumentName.of(entry),size)
    }

    @ViewBuilder var rangeWarning:some View {
        if let id=hearAs,let entry=InstrumentCatalog.entry(id) {
            let check=VoiceNotes.outOfRange(notes,instrument:entry)
            if check.below>0 {
                LuzNotice(kind:.caution,text:LocalizedStringKey(String(format:NSLocalizedString("%lld notes are below the range of %@ (%@) and may sound unnatural.",comment:"Voice"),check.below,VoiceInstrumentName.of(entry),noteName(check.lowest))),
                          actions:[("Up an octave",{transpose(1)})])
                    .accessibilityIdentifier("voice.range-warning")
                Button("Up an octave"){transpose(1)}.frame(minHeight:44).accessibilityIdentifier("voice.range.octave-up")
            }else if check.above>0 {
                LuzNotice(kind:.caution,text:LocalizedStringKey(String(format:NSLocalizedString("%lld notes are above the range of %@ (%@) and may sound unnatural.",comment:"Voice"),check.above,VoiceInstrumentName.of(entry),noteName(check.highest))))
                    .accessibilityIdentifier("voice.range-warning")
            }
        }
    }

    /// Listen before applying: the original voice, the result alone, or with the song.
    var listenPanel:some View {
        let blocked=applying || capture.isCapturing || capture.state == .analyzing || (listenSource != .voice && (resultIsEmpty || applied))
        return AuditionBar(screen:"voice",source:$listenSource,sources:listenSources,playing:listening,enabled:!blocked,caption:LocalizedStringKey(listenCaption),play:startListening,stop:stopListening)
            .onChange(of:target){_,_ in if session.harmonyPreview{startListening()}}
    }

    var listenSources:[(ListenSource,LocalizedStringKey)] {
        switch resultMode {
        case .melody:[(.voice,"voice.listen.voice"),(.midi,"Notes"),(.beat,"Notes + beat")]
        case .beatbox:[(.voice,"voice.listen.voice"),(.midi,"voice.listen.beat"),(.beat,"Beat + song")]
        case .chords:[(.voice,"voice.listen.voice"),(.midi,"Notes"),(.beat,"Notes + beat")]
        }
    }

    var resultIsEmpty:Bool {
        switch resultMode {
        case .melody:notes.isEmpty
        case .beatbox:hits.isEmpty
        case .chords:chords.isEmpty
        }
    }

    var listenCaption:String {
        switch listenSource {
        case .voice:return "Your recording exactly as it was captured."
        case .midi:return "Only the recognised notes, on the melody sound. Nothing is added to the project until you apply the melody."
        case .beat:return "The notes in the section with the beat, as they will sound in the song. Nothing is added to the project until you apply the melody."
        }
    }

    var claudeReady:Bool{Build59Launch.current.claudeStub || ClaudeAccess.ready}

    /// "Tidy up with Claude": Claude gets only the notes, never the recording.
    @ViewBuilder var claudePanel:some View {
        if let tidied {
            VStack(alignment:.leading,spacing:10){
                // 66: who made this version, always.
                AIOriginMark(origin:.claude)
                Text(verbatim:String(format:NSLocalizedString("Claude removed %lld stray notes, evened the rhythm of %lld and kept the vibrato.",comment:"Voice Claude"),tidied.removed,tidied.evened)).font(.subheadline)
                ABCompare(playing:claudePlaying,a:"A · As sung",b:"B · After Claude",audition:{side in auditionTidy(side)},stop:{claudePlaying=nil;session.endHarmonyPreview()},identifiers:("voice.claude.a","voice.claude.b","voice.claude.stop"))
                HStack{
                    Button("Keep Claude's version"){keepTidy()}.frame(minHeight:44).accessibilityIdentifier("voice.claude.keep")
                    Spacer()
                    Button("Back to as sung"){revertTidy()}.frame(minHeight:44).accessibilityIdentifier("voice.claude.revert")
                }
            }
            .padding(14).background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
        }else {
            VStack(alignment:.leading,spacing:4){
                Button{tidyUp()}label:{HStack{if tidyWorking{ProgressView()};Label("Tidy up with Claude",systemImage:"sparkles")}.frame(maxWidth:.infinity,minHeight:44)}
                    .buttonStyle(StudioQuietButtonStyle()).disabled(!claudeReady || notes.isEmpty || draftLocked || tidyWorking).accessibilityIdentifier("voice.claude.tidy")
                if tidyWorking {
                    // 66: what Claude is doing for this task, and Stop.
                    HStack{
                        Text(verbatim:AIStrings.t(ClaudeProgress.lines[VoiceTidyTask.profile.id] ?? ClaudeProgress.fallbackLine)).font(.caption).foregroundStyle(Color.muted)
                        Spacer()
                        Button(role:.cancel){stopTidy()}label:{Label(AIStrings.t("Stop"),systemImage:"stop.circle")}.frame(minHeight:44).accessibilityIdentifier("voice.claude.stop-request")
                    }
                } else {
                    Text(verbatim:claudeReady ? claudeCaption:NSLocalizedString("Needs a Claude key in Settings",comment:"Voice Claude")).font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }

    var claudeCaption:String {
        let model=ClaudePipeline.model(for:VoiceTidyTask.profile,chosen:ClaudeSettings.load().model,everyTask:UserDefaults.standard.bool(forKey:ClaudeRunner.everyTaskKey))
        return String(format:NSLocalizedString("Claude gets only the notes, not your voice recording · Claude · %@ · about %@",comment:"Voice Claude"),model.title,"$0.01")
    }

    var eventEditor:some View {
        VStack(spacing:10){
            ScrollView(.horizontal){HStack{ForEach(notes){n in Button{selected=n.id}label:{Text(verbatim:noteName(n.pitch)).font(.caption.monospaced()).padding(12).frame(minHeight:44).background(selected==n.id ? Color.record.opacity(0.2):Color.panel,in:RoundedRectangle(cornerRadius:8,style:.continuous))}.buttonStyle(StudioQuietButtonStyle())}}}
            if let note {
                Stepper(value:Binding(get:{note.pitch},set:{v in edit{$0.pitch=v}}),in:0...127){Text(verbatim:noteName(note.pitch))}.accessibilityLabel("Note pitch").accessibilityValue(Text(verbatim:noteName(note.pitch))).accessibilityIdentifier("voice.pitch")
                HStack{Button("Octave down"){edit{$0.pitch=max(0,$0.pitch-12)}};Spacer();Button("Octave up"){edit{$0.pitch=min(127,$0.pitch+12)}}}.frame(minHeight:44)
                Stepper("Start: \(note.tick) ticks",onIncrement:{move(note.tick+120)},onDecrement:{move(note.tick-120)})
                Stepper("Length: \(note.duration) ticks",onIncrement:{edit{$0.duration=min(noteLimit-$0.tick,$0.duration+120)}},onDecrement:{edit{$0.duration=max(1,$0.duration-120)}})
                if note.expression != nil{Button("Clear expression"){edit{$0.expression=nil}}.frame(minHeight:44)}
                Button("Delete note",role:.destructive){notes.removeAll{$0.id==note.id};selected=notes.first?.id;if notes.isEmpty{session.endHarmonyPreview()}else{notesChanged()}}.frame(minHeight:44)
            }
        }.font(.subheadline).disabled(draftLocked)
    }

    /// Ticks a note may reach: the part, or (a free take) the song's limit.
    var noteLimit:Int{context?.freeTake == true ? songTickLimit-(context?.sectionStart ?? 0):sectionLength}
}

// MARK: - Beatbox and chords results (design 5.6, 5.7)

extension VoiceToMIDIView {
    func beatboxResult(_ result:VoiceCaptureResult)->some View {
        let counts=BeatboxTranscriber.counts(hits)
        return VStack(alignment:.leading,spacing:16){
            Text(verbatim:String(format:NSLocalizedString("%lld hits · kick %lld · snare %lld · hat %lld",comment:"Beatbox"),counts.total,counts.kick,counts.snare,counts.hat))
                .font(.headline).accessibilityIdentifier("voice.hit-count")
            if !hits.isEmpty{VoiceBeatboxLanes(hits:hits,duration:result.transcription.duration,change:{index,kind in changeHit(index,kind)},enabled:!draftLocked)}
            StudioSegments(title:"Rhythm",selection:$beatQuantize,options:[(0,"As sung"),(1,"1/16"),(2,"1/8")],identifier:"voice.beatbox.quantize").disabled(draftLocked)
            Text(verbatim:String(format:NSLocalizedString("Play on: %@ ›",comment:"Beatbox kit"),drumKitName)).font(.subheadline).foregroundStyle(Color.muted).frame(minHeight:44).accessibilityIdentifier("voice.beatbox.kit")
            listenPanel
            Text("The beat lands as a new “Beatbox” take on the drum track; the old one stays in takes.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    var drumKitName:String {
        guard let drums=session.project.tracks.first(where:{$0.role == .drums})else{return ""}
        if let entry=InstrumentCatalog.entry(drums.studioSound){return VoiceInstrumentName.of(entry)}
        return drums.displayName
    }

    func chordsResult(_ result:VoiceCaptureResult)->some View {
        VStack(alignment:.leading,spacing:16){
            Text(verbatim:String(format:NSLocalizedString("%lld chords · %lld worth checking",comment:"Voice chords"),chords.count,chords.filter(\.isUnsure).count))
                .font(.headline).accessibilityIdentifier("voice.chord-count")
            if !chords.isEmpty{VoiceChordStrip(chords:chords,choose:{index,chord in chooseChord(index,chord)},remove:{index in _ = chords.remove(at:index)},enabled:!draftLocked)}
            chipsRow(result)
            Toggle("Also a note draft (less accurate)",isOn:$draftNotes).frame(minHeight:44).disabled(draftLocked).accessibilityIdentifier("voice.chords.draft-notes")
                .onChange(of:draftNotes){_,_ in resetNotes()}
            listenPanel
            Text(verbatim:String(format:NSLocalizedString("Chords in “%@” will be replaced. Other parts stay as they are.",comment:"Voice chords"),context?.sectionName ?? session.section.name)).font(.caption).foregroundStyle(Color.muted)
        }
    }
}

// MARK: - The bottom bar

extension VoiceToMIDIView {
    @ViewBuilder var bottomBar:some View {
        if result != nil && !applied {
            HStack(spacing:10){
                Button{apply()}label:{HStack{if applying{ProgressView()};Text(LocalizedStringKey(applyTitle))}.foregroundStyle(Color.ink).frame(maxWidth:.infinity,minHeight:StudioMetrics.actionHeight)}
                    .luzFloatingAction(prominent:true).disabled(applyBlocked).accessibilityIdentifier("voice.apply")
                if resultMode == .melody {
                    Button{apply(thenBacking:true)}label:{Text("+ backing").frame(minHeight:StudioMetrics.actionHeight)}
                        .luzFloatingAction().disabled(applyBlocked).accessibilityIdentifier("voice.phrase-backing")
                }
            }
            .padding(.horizontal,StudioMetrics.standard).padding(.bottom,6)
        }
    }

    var applyTitle:String {
        switch resultMode {
        case .melody:"Add melody"
        case .beatbox:"Add beat"
        case .chords:"Use chords"
        }
    }

    var applyBlocked:Bool{resultIsEmpty || stale || applying || capture.isCapturing || capture.state == .analyzing}
}

// MARK: - Lifecycle

extension VoiceToMIDIView {
    func lifecycle<Content:View>(_ content:Content)->some View {
        content
            .onChange(of:capture.resultVersion){_,_ in resultArrived()}
            .onChange(of:capture.state){_,state in stateChanged(state)}
            .onChange(of:mode){_,value in modeChanged(value)}
            .onReceive(Timer.publish(every:0.1,on:.main,in:.common).autoconnect()){_ in capture.pollOriginal()}
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:RunLoop.main)){note in interrupted(note)}
            .onChange(of:phase){_,value in if value == .background{capture.stop();capture.stopOriginal();session.endHarmonyPreview()}}
            .onDisappear{capture.discard();session.endHarmonyPreview();restoreAudio();tidyTask?.cancel()}
            .task{await loadFixture()}
            // 66 · App Store 5.1.2(i): what the tidy-up sends (only the notes), where, and the policies, before it goes.
            // There is no tidy-up on this iPhone: "Not now" keeps the notes as sung.
            .sheet(isPresented:Binding(get:{tidyConsent != nil},set:{if !$0{tidyConsent=nil}})){
                if let scope=tidyConsent{AIConsentSheet(scope:scope,allow:{tidyConsent=nil;tidyUp()},cancel:{tidyConsent=nil})}
            }
    }

    /// UI tests only: the build-58 draft fixture or a named synthetic take, never the microphone.
    func loadFixture()async {
        guard synthetic else{return}
        do {
            if let name=Build59Launch.current.voiceFixture,let fixture=VoiceFixtures.make(name,bpm:session.project.bpm) {
                mode=fixture.mode;free=fixture.freeTake
                pendingContext=try makeContext(minimumLead:0,playing:false)
                await capture.loadFixture(named:name,bpm:session.project.bpm,calibration:calibration)
            }else {
                pendingContext=try makeContext(minimumLead:0,playing:false)
                await capture.loadFixture()
            }
        }catch{self.error=error.localizedDescription}
    }

    func resultArrived() {
        guard let result=capture.result else{return}
        if let pendingContext{context=pendingContext;self.pendingContext=nil}
        tookFirst=true;keyChoice=nil;tidied=nil;sungNotes=nil;claudePlaying=nil
        let transcription=result.transcription
        if transcription.mode != mode{mode=transcription.mode}
        hits=transcription.hits;chords=transcription.chords
        resetNotes()
    }

    func stateChanged(_ state:VoiceCaptureController.State) {
        if state == .analyzing || state == .idle || state == .ready || state == .interrupted{restoreAudio()}
        slowAnalysis=false
        if state == .analyzing {
            Task{try? await Task.sleep(for:.milliseconds(300));if capture.state == .analyzing{slowAnalysis=true}}
        }
    }

    /// Another mode with a take already there: the same recording is analysed again.
    func modeChanged(_ value:VoiceMode) {
        guard let result=capture.result,result.transcription.mode != value,result.transcription.source != .fixture,!draftLocked else{return}
        session.endHarmonyPreview()
        capture.reanalyze(mode:value,calibration:calibration)
    }

    func interrupted(_ notification:Notification) {
        let raw=notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if let raw,AVAudioSession.InterruptionType(rawValue:raw) == .ended{return}
        capture.interrupt();capture.stopOriginal()
    }

    func restoreAudio(){if let lease=microphoneLease{microphoneLease=nil;session.endMicrophone(lease)}}
}

// MARK: - Recording and placing

extension VoiceToMIDIView {
    private func makeContext(minimumLead:Double,playing:Bool?=nil)throws->VoiceReviewContext {
        session.audio.refreshClock()
        let project=session.project
        let plan:VoiceCapturePlan
        if free{plan=try VoiceCapturePlan.free(project:project,sectionID:session.section.id,minimumLead:minimumLead)}
        else{plan=try VoiceCapturePlan.make(project:project,selectedSectionID:session.section.id,tick:session.audio.tick,playing:playing ?? session.audio.playing,loop:session.loop,range:session.loopRange,minimumLead:minimumLead)}
        guard let section=project.sections.first(where:{$0.id==plan.sectionID})else{throw MusicError.invalidProject}
        return VoiceReviewContext(projectID:project.id,revision:project.revision,sectionID:section.id,sectionName:section.name,sectionStart:section.start,sectionLength:section.length,captureBPM:project.bpm,scaleRoot:project.keyRoot,minor:project.minor,plan:plan)
    }

    /// "Hear the instrument while I sing" for this take, when it is on and the route allows it.
    func liveMonitorForTake()->VoiceLiveMonitor? {
        guard mode == .melody,liveMonitor,VoiceLiveAvailability.current(session.audio) == .ready,let track=liveTrack,
              let index=session.project.tracks.firstIndex(where:{$0.id==track.id})else{return nil}
        return VoiceLiveMonitor(midi:session.midi,audio:session.audio,track:track,index:index)
    }

    func record(){
        guard !draftLocked else{return}
        session.endHarmonyPreview();capture.stopOriginal();session.finishTake();error=nil;pendingContext=nil;tidied=nil;sungNotes=nil
        guard session.ensureAudio()else{error=session.audio.error;return}
        // A free take has no beat.
        if free && session.audio.playing{session.audio.stop()}
        guard let lease=session.beginMicrophone(stop:{capture.stop();capture.stopOriginal()})else{return}
        microphoneLease=lease
        let monitor=liveMonitorForTake()
        let takeMode=mode,takeFree=free,taught=calibration,withCountIn=countIn
        Task{
            guard session.ownsMicrophone(lease)else{return}
            let bpm=session.project.bpm
            let previousEngine=session.audio.captureEngine
            await capture.start(audio:session.audio,bpm:bpm,duration:VoiceTake.maximumSeconds,countIn:withCountIn,mode:takeMode,freeTake:takeFree,calibration:taught,live:monitor,schedule:{lead in
                do {
                    guard session.ownsMicrophone(lease),session.project.bpm==bpm else{throw AssistantError.stale}
                    let planned=try makeContext(minimumLead:lead)
                    pendingContext=planned
                    return planned.plan.delay
                }catch{self.error=error.localizedDescription;return nil}
            },scheduleDuration:{pendingContext?.plan.duration})
            if session.audio.captureEngine !== previousEngine,session.audio.isPrepared{session.sync()}
            if !capture.isCapturing{session.endMicrophone(lease);if microphoneLease==lease{microphoneLease=nil}}
        }
    }

    /// The take's seconds → ticks: at the tempo it was sung against, or (a free take) the song's
    /// tempo now, starting at its first note — on the take's own beat once that tempo is the song's.
    private func noteContext(_ context:VoiceReviewContext,transcription:VoiceTranscription)->VoiceNoteContext {
        let project=session.project
        guard context.freeTake else {
            return VoiceNoteContext.make(project:project,sectionID:context.sectionID,offsetTicks:context.plan.offsetTicks,length:context.plan.captureTicks,key:keyChoice,bpm:context.captureBPM)
        }
        let first=transcription.notes.first?.onset ?? 0
        var start=max(0,first-0.02)
        if let tempo=transcription.tempo,abs(Double(tempo.songBPM)-project.bpm)<=1,let beat=tempo.beats.last(where:{$0<=first+0.03}){start=beat}
        return VoiceNoteContext.make(project:project,sectionID:context.sectionID,offsetTicks:0,length:noteLimit,key:keyChoice,bpm:project.bpm,startSeconds:start)
    }

    func resetNotes(){
        guard !draftLocked,let result=capture.result,let context else{return}
        session.endHarmonyPreview()
        let transcription=result.transcription
        guard transcription.mode == .melody || (transcription.mode == .chords && draftNotes)else{notes=[];selected=nil;return}
        let source=VoiceNotes.events(transcription.notes,options:options,context:noteContext(context,transcription:transcription))
        do{notes=try context.plan.placeAny(source,sectionLength:context.sectionLength);selected=notes.first?.id}catch{self.error=error.localizedDescription}
    }

    func rebase(){
        guard !draftLocked else{return}
        guard var current=context,current.projectID==session.project.id,let section=session.project.sections.first(where:{$0.id==current.sectionID}),
              current.freeTake || current.plan.offsetTicks+current.plan.captureTicks<=section.length else{error=NSLocalizedString("The recorded section is no longer compatible. Restore it or record a new melody.",comment:"");return}
        let previous=context
        current.revision=session.project.revision;current.sectionName=section.name;current.sectionStart=section.start;current.sectionLength=section.length;current.scaleRoot=session.project.keyRoot;current.minor=session.project.minor
        context=current
        do{_ = try candidate();error=nil;session.endHarmonyPreview()}catch{context=previous;self.error=error.localizedDescription}
    }

    /// The melody on its track (a new one unless a destination is chosen), with `sound` on it.
    func placement(notes chosen:[NoteEvent]?=nil,sound:String?=nil)throws->VoicePlacement {
        guard !stale,let context,let result=capture.result else{throw AssistantError.stale}
        let placed=try Arrangement.voiceCandidate(session.project,sectionID:context.sectionID,target:target,notes:chosen ?? notes,source:result.record,extending:context.freeTake)
        guard let sound,StudioSoundID.isValid(sound),let index=placed.project.tracks.firstIndex(where:{$0.id==placed.trackID})else{return placed}
        var project=placed.project
        project.tracks[index].studioSound=sound
        try project.validate()
        return VoicePlacement(project:project,trackID:placed.trackID)
    }

    /// The hits as a new "Beatbox" take over the part.
    func beatboxProject()throws->Project {
        guard !stale,let context else{throw AssistantError.stale}
        let bpm=context.freeTake ? session.project.bpm:context.captureBPM
        let ticksPerSecond=bpm/60*Double(ppq)
        let shift=context.freeTake ? max(0,(hits.first?.onset ?? 0)-0.02):0
        let placed=hits.map{hit in (tick:context.plan.offsetTicks+Int(((hit.onset-shift)*ticksPerSecond).rounded()),pad:hit.kind.pad,velocity:hit.velocity)}
            .filter{$0.tick>=0 && $0.tick<context.sectionLength}
        let timing=[TakeTiming.natural,TakeTiming(.sixteenth),TakeTiming(.eighth)][min(2,max(0,beatQuantize))]
        return try Arrangement.beatboxCandidate(session.project,sectionID:context.sectionID,hits:placed,timing:timing).project
    }

    /// The part's chords replaced by the ones found.
    func chordsProject()throws->Project {
        guard !stale,let context else{throw AssistantError.stale}
        let bpm=context.freeTake ? session.project.bpm:context.captureBPM
        let shift=context.freeTake ? (capture.result?.transcription.tempo?.firstBeat ?? 0):0
        let events=ChordTranscriber.events(chords,bpm:bpm,length:context.sectionLength-context.plan.offsetTicks,offsetSeconds:shift).map{event in var moved=event;moved.tick+=context.plan.offsetTicks;return moved}
        return try Arrangement.chordsCandidate(session.project,sectionID:context.sectionID,chords:events)
    }

    /// What the take adds, for listening: the song and the track that changes.
    func candidate()throws->(project:Project,track:UUID?) {
        switch resultMode {
        case .melody:let placed=try placement(sound:hearAs);return (placed.project,placed.trackID)
        case .beatbox:let project=try beatboxProject();return (project,project.tracks.first{$0.role == .drums}?.id)
        case .chords:let project=try chordsProject();return (project,project.tracks.first{$0.role == .harmony}?.id)
        }
    }

    /// `thenBacking` (57): after the melody lands, open "Backing under my phrase" on its track.
    func apply(thenBacking:Bool=false){
        guard !draftLocked,let result=capture.result,let context else{return}
        capture.stopOriginal();session.endHarmonyPreview()
        do {
            switch resultMode {
            case .melody:commitVoice(try placement(sound:keepSound ? hearAs:nil),result:result,context:context,thenBacking:thenBacking)
            case .beatbox:commitEdit(try beatboxProject(),context:context)
            case .chords:
                let project=try chordsProject()
                if draftNotes && !notes.isEmpty {
                    commitVoice(try Arrangement.voiceCandidate(project,sectionID:context.sectionID,target:nil,notes:notes,source:result.record,extending:context.freeTake),result:result,context:context,thenBacking:false)
                }else{commitEdit(project,context:context)}
            }
        }catch{self.error=error.localizedDescription}
    }

    private func commitVoice(_ placement:VoicePlacement,result:VoiceCaptureResult,context:VoiceReviewContext,thenBacking:Bool) {
        applying=true
        Task{do{let saved=try await session.applyVoice(placement,data:result.data,record:result.record,projectID:context.projectID,revision:context.revision);applied=true;applying=false
            if saved{if thenBacking{session.noteTrackID=placement.trackID;session.generatorBars=nil;session.sheet = .phraseBacking}else{dismiss()}}else{error=session.saveError}}catch{applying=false;self.error=error.localizedDescription}}
    }

    /// Beatbox and chords: one edit, one Undo (the recording is not kept for these).
    private func commitEdit(_ project:Project,context:VoiceReviewContext) {
        guard session.project.id==context.projectID,session.project.revision==context.revision else{error=AssistantError.stale.localizedDescription;return}
        let before=session.project.revision
        session.edit{$0=project}
        if session.project.revision != before{applied=true;dismiss()}else{error=session.message}
    }
}

// MARK: - Listening, editing and choices

extension VoiceToMIDIView {
    func stopListening(){capture.stopOriginal();session.endHarmonyPreview();claudePlaying=nil}
    func startListening(){
        switch listenSource {
        case .voice:original()
        case .midi:audition(solo:true)
        case .beat:audition(solo:false)
        }
    }
    func original(){guard !applying,!capture.isCapturing,capture.state != .analyzing else{return};session.endHarmonyPreview();session.audio.stop();do{if !capture.originalPlaying{try capture.toggleOriginal()}}catch{self.error=error.localizedDescription}}

    /// Auditions the candidate without touching the project; `solo` plays only what the take adds.
    func audition(solo:Bool){
        guard !draftLocked,!resultIsEmpty else{return};capture.stopOriginal()
        do {
            let found=try candidate()
            var preview=found.project
            if solo,let track=found.track{for index in preview.tracks.indices{preview.tracks[index].solo=preview.tracks[index].id==track}}
            if let section=preview.sections.first(where:{$0.id==context?.sectionID}){session.previewHarmony(preview,section:section)}
        }catch{self.error=error.localizedDescription}
    }

    /// A note correction while the audition plays swaps in the corrected notes.
    func notesChanged(){if session.harmonyPreview && listenSource != .voice{startListening()}}
    func edit(_ action:(inout NoteEvent)->Void){guard !draftLocked else{return};if let index=notes.firstIndex(where:{$0.id==selected}){action(&notes[index])};notesChanged()}
    func move(_ tick:Int){edit{$0.tick=max(0,min(noteLimit-$0.duration,tick))}}
    func transpose(_ octaves:Int){guard !draftLocked else{return};notes=VoiceNotes.transposed(notes,octaves:octaves);notesChanged()}

    /// "Make it the song key": one edit, one Undo; the notes follow.
    func adoptKey(_ key:KeyCandidate){
        guard !draftLocked else{return}
        let before=session.project.revision
        session.edit{project in project.keyRoot=key.root;project.minor=key.isMinor}
        guard session.project.revision != before,var current=context else{return}
        current.revision=session.project.revision;current.scaleRoot=key.root;current.minor=key.isMinor
        context=current;keyChoice=nil;resetNotes()
    }

    /// "Make it the song tempo" (a free take): one edit, one Undo; the notes land on its beats.
    func adoptTempo(_ bpm:Double){
        guard !draftLocked,(40...240).contains(bpm)else{return}
        let before=session.project.revision
        session.edit{$0.bpm=bpm}
        guard session.project.revision != before,var current=context else{return}
        current.revision=session.project.revision;current.captureBPM=bpm
        context=current;resetNotes()
    }

    /// A "Hear as…" chip plays the melody on that instrument right away (a second tap turns it off).
    func chooseHearAs(_ id:String){
        guard !draftLocked else{return}
        hearAs=hearAs==id ? nil:id
        guard let chosen=hearAs else{session.endHarmonyPreview();return}
        auditionHearAs(chosen)
    }

    /// The browser's pick always selects (it never toggles off).
    func pickHearAs(_ id:String){
        guard !draftLocked,InstrumentCatalog.entry(id) != nil else{return}
        hearAs=id
        auditionHearAs(id)
    }

    private func auditionHearAs(_ id:String){
        Task{
            if let bank=try? await SoundBankLibrary.shared.prepareStudioSound(id){session.audio.samples.insertStudio(bank)}
            listenSource = .midi;startListening()
        }
    }

    func changeHit(_ index:Int,_ kind:BeatboxClass?){
        guard !draftLocked,hits.indices.contains(index)else{return}
        if let kind{hits[index].kind=kind;hits[index].confidence=1}else{hits.remove(at:index)}
        notesChanged()
    }

    func chooseChord(_ index:Int,_ chord:Chord){
        guard !draftLocked,chords.indices.contains(index)else{return}
        chords[index].chord=chord;chords[index].confidence=1
        notesChanged()
    }

    /// Claude tidies the notes (only the notes are sent, never the recording).
    func tidyUp(){
        guard claudeReady,!notes.isEmpty,let context else{return}
        let input=VoiceTidyTask.Input(notes:notes,bpm:context.captureBPM,keyName:session.project.scaleName,length:noteLimit,language:ClaudeRunner.language,revision:session.project.revision)
        tidyWorking=true
        tidyTask?.cancel()
        tidyTask=Task{
            do {
                let output:VoiceTidyResult
                if Build59Launch.current.claudeStub {
                    let data=try ClaudePipeline.envelope(VoiceTidyTask.fixturePlan(input))
                    output=try ClaudePipeline.decode(VoiceTidyTask.self,data:data,input:input).0.output
                }else{output=try await ClaudeRunner.run(VoiceTidyTask.self,input:input,settings:ClaudeSettings.load()).result.output}
                try Task.checkCancellation()
                sungNotes=notes;tidied=output
            }catch is CancellationError {
            }catch{
                // 66: a kind of data not allowed yet asks first (the sheet), never only an error line.
                if let scope=(error as? ClaudeTaskError)?.missingScope{tidyConsent=scope}
                else if !Task.isCancelled{self.error=error.localizedDescription}
            }
            tidyWorking=false;tidyTask=nil
        }
    }
    /// 66 · Stop: the notes stay as sung.
    func stopTidy(){tidyTask?.cancel();tidyTask=nil;tidyWorking=false}
    func keepTidy(){if let tidied{notes=tidied.notes;selected=notes.first?.id};tidied=nil;sungNotes=nil;claudePlaying=nil;session.endHarmonyPreview()}
    func revertTidy(){if let sungNotes{notes=sungNotes};tidied=nil;self.sungNotes=nil;claudePlaying=nil;session.endHarmonyPreview()}
    func auditionTidy(_ side:ABCompare.Side){
        let chosen=side == .a ? (sungNotes ?? notes):(tidied?.notes ?? notes)
        do {
            let placed=try placement(notes:chosen,sound:hearAs)
            var preview=placed.project
            for index in preview.tracks.indices{preview.tracks[index].solo=preview.tracks[index].id==placed.trackID}
            if let section=preview.sections.first(where:{$0.id==context?.sectionID}){session.previewHarmony(preview,section:section);claudePlaying=side}
        }catch{self.error=error.localizedDescription}
    }
}
