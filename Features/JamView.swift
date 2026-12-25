import SwiftUI
import MusicDomain
struct JamView: View {
    @Bindable var session: Session
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var scenePhase
    @State private var steps = false
    /// 57: the handpan map instead of the pads (only when the song has a handpan scale).
    @State private var scaleMap = false
    private var hasScaleMap: Bool { session.project.instrumentPitches != nil }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showGuide=false
    @State private var selectedPad = 0
    @State private var stepBar = 0
    /// I24: step resolution, remembered on this device.
    @AppStorage("jam.stepDivision") private var stepDivisionRaw = StepDivision.sixteenth.rawValue
    private var stepDivision: StepDivision { StepDivision(rawValue: stepDivisionRaw) ?? .sixteenth }
    @State private var velocity = 100.0
    /// 66 · J: what a tap on a step edits (On/Off · Velocity · Chance · Repeats); editing a value lights the step.
    @AppStorage("jam.step-mode") private var stepModeRaw = StepEditMode.onOff.rawValue
    private var stepMode: StepEditMode { StepEditMode(rawValue: stepModeRaw) ?? .onOff }
    @State private var pressed: Set<Int> = []
    /// U37: pads that just sounded from the song (or a hit) light up for a moment.
    /// 84: in an object of its own, so the screen with its menus is not drawn anew at every hit of the song.
    @State private var lights = PadLights()
    /// Luz: the last hit's velocity per pad scales its light.
    @State private var padVelocity: [Int: Int] = [:]
    @AppStorage("jam.haptics") private var padHaptics = false
    /// Pocket beat: kick, snare and hats as lanes at once (musician feedback).
    @AppStorage("jam.lanes") private var lanes = true
    @AppStorage("jam.lesson") private var lessonID = ""
    /// 61 · I: the iPad shell's class (`.phone` everywhere else, so the iPhone keeps its two layouts).
    @Environment(\.tablet) private var tablet
    var body:some View{
        Group{if tablet.layout.isTablet{tabletJam}else if verticalSize == .compact{compactJam}else{GeometryReader{geometry in ScrollView(.vertical){regularJam(compact:geometry.size.height<500)}.scrollDisabled(!pressed.isEmpty)}.ignoresSafeArea(.keyboard)}}
            // 58-LG: no glass and no blur on Jam (real-time rule). The shell's chrome turns solid
            // here (luzSolidChrome) and the scroll edge effect under it is hidden.
            .scrollEdgeEffectHidden(true,for:.all)
            .onChange(of:drumPattern?.id){_,_ in stepBar=0}
            .onChange(of:drumPattern?.length){_,length in stepBar=min(stepBar,max(0,(length ?? barTicks)/barTicks-1))}
            .onChange(of:scenePhase){_,phase in if phase != .active{pressed=[]}}
            .onChange(of:session.performance.replaying){_,replaying in if replaying{pressed=[]}}
            .onDisappear{pressed=[];lights.clear()}
            // U37: a pad lights while the song plays it (counts read from the kernel with the meters).
            .onEngineChange(of:{session.audio.padHits}){old,new in
                let lit=Set(new.indices.filter{$0<old.count && new[$0] != old[$0]})
                if !lit.isEmpty{lights.flash(lit,seconds:EcoMode.padGlow(lowPower:Luz.ecoMode))}
            }
            .onAppear{_ = session.ensureAudio()}
    }
    private func regularJam(compact:Bool)->some View {
        VStack(spacing:14){
            // Small iPhones: the kit's sound names the screen, so the heading row folds into the
            // sound row and all sixteen pads stay above the transport. The sound button keeps one
            // structural position either way: re-creating it would close the sheets it presents.
            let tight = compact && !dynamicType.isAccessibilitySize
            if !tight {jamHeading.padding(.top,12)}
            if focusedClip != nil{clipFocus}
            HStack(spacing:tight ? 8:10){
                soundControl
                InstrumentKeyboardButton(session: session, compact: true)
                if tight{editorMode}else{JamBeatIndicator(session:session)}
            }.padding(.top,tight ? 8:0)
            recordingControls
            if session.recording || session.armed{recordingStatus}
            if steps {stepEditor.disabled(session.performance.contextActive)}else if scaleMap && hasScaleMap{JamScaleSurface(session:session,height:compact ? 264:312)}else if dynamicType.isAccessibilitySize{accessiblePads}else{padGrid(height:(compact ? 264:312)-(compact && (session.recording || session.armed) ? 24:0)).disabled(session.performance.replaying).allowsHitTesting(!session.performance.replaying)}
            if !steps && !(scaleMap && hasScaleMap){HStack{Text("Touch to play · grid shapes the recording").font(.caption2).foregroundStyle(Color.muted);Spacer(minLength:4);RouteBadge(session:session)}.frame(maxWidth:.infinity,alignment:.leading)}
            recordingGuide
            BeatMachineEntry{session.presentEditor(.beatMachine)}.disabled(session.performance.contextActive || session.recording || session.armed)
            if hasBeat{GrooveEntry(session:session)}
            CoachTipBanner(tips:steps ? [.stepHold,.stepSize]:[.beatMachine])
            // U12: an empty beat suggests how to start instead of showing nothing.
            if (drumPattern?.drums.isEmpty ?? true) && !session.recording && !session.armed {
                EmptyStateCard(screen:"jam",symbol:"square.grid.2x2",message:"No beat yet. Record it on the pads or place hits on the steps.",actions:[
                    .init(title:"Record",symbol:"record.circle"){session.record()},
                    .init(title:"Steps",symbol:"square.grid.4x3.fill"){steps=true},
                    .init(title:"Beat machine",symbol:"square.grid.4x3.fill"){session.presentEditor(.beatMachine)}
                ]).disabled(session.performance.contextActive)
            }
            // Musician feedback: every playing layer, with Mute, Solo and Clear in one place.
            DrumLayersView(session:session,pattern:drumPattern,bar:steps ? stepBar:nil)
            if session.audio.wirelessOutput{Text("For tighter timing, use the speaker or wired headphones.").font(.caption2).foregroundStyle(Color.drums).frame(maxWidth:.infinity,alignment:.leading)}
            if let lesson=lessonID=="assignment" ? session.project.assignment.map(DrumLesson.assignment):DrumLesson.library.first(where:{$0.id==lessonID}){DrumLessonPanel(lesson:lesson,played:drumPattern?.drums ?? [],bars:min(4,max(1,(drumPattern?.length ?? barTicks)/barTicks))){lessonID=""}}
            Spacer(minLength:0)
        }.padding(.horizontal,18).padding(.bottom,16)
    }
    /// 85: there are strokes for the groove (ghost notes, swing, the snare's place) to play.
    private var hasBeat:Bool{drumPattern?.drums.isEmpty == false || session.project.drumTouch != nil}
    @ViewBuilder private var jamHeading:some View {
        if dynamicType.isAccessibilitySize{
            VStack(alignment:.leading,spacing:12){Text("Pocket kit").font(.title2.weight(.semibold));editorMode}
        }else{
            HStack(spacing:12){Text("Pocket kit").font(.title2.weight(.semibold)).tracking(-0.5);Spacer(minLength:0);editorMode}
        }
    }
    @ViewBuilder private var recordingControls:some View {
        if dynamicType.isAccessibilitySize{
            VStack(spacing:8){HStack{loopControl;Spacer(minLength:8);recordingOptions};HStack{quantizeControl;Spacer(minLength:8);metronomeControl}}
        }else{
            HStack(spacing:6){loopControl;quantizeControl;Spacer(minLength:0);metronomeControl;recordingOptions}
        }
    }
    // 65: a song with parts plays through unless asked to loop, so the menu says when the loop is off, picking
    // a length turns it on, and "Loop off" lets the song play on.
    private var loopControl:some View{
        Menu{ForEach(session.loopLengthOptions,id:\.self){n in Button("\(n) bars"){session.setLoop(bars:n,enabled:true)}};if session.loop{Button("Loop off"){session.releaseLoop()}}}label:{HStack(spacing:6){Image(systemName:"repeat").foregroundStyle(session.loop ? Color.drums:Color.muted);if session.loop{Text("\(session.loopBars) bars").monospacedDigit()}else{Text("Loop off")};Image(systemName:"chevron.down").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.muted)}.modifier(JamUtilitySurface())}.disabled(session.performance.contextActive)
    }
    private var quantizeControl:some View{
        // 55: recorded hits stay as played, or are pulled to a grid; each take can change it later.
        Menu{
            Section("Recorded hits"){
                ForEach(Quantize.menu,id:\.rawValue){q in Button{session.quantize=q}label:{if session.quantize==q{Label(LocalizedStringKey(q.label),systemImage:"checkmark")}else{Text(LocalizedStringKey(q.label))}}}
            }
            if session.quantize != .off{QuantizeFeelMenu(session:session)}
        }label:{HStack(spacing:6){Text("Q").foregroundStyle(Color.drums);Text(LocalizedStringKey(session.quantize.label)).monospacedDigit()}.modifier(JamUtilitySurface())}.disabled(session.performance.contextActive).accessibilityIdentifier("jam.timing")
    }
    private var metronomeControl:some View{
        IconButton(symbol:"metronome",label:"Metronome",color:.muted,isOn:session.metronome){session.metronome.toggle();session.audio.metronome(session.metronome)}
    }
    private var recordingOptions:some View{
        Menu{Toggle("Count-in",isOn:$session.countIn);Toggle("Overdub",isOn:$session.overdub);Toggle("Velocity from touch",isOn:$session.padVelocityFromTouch);Toggle("Haptics on hits",isOn:$padHaptics);Picker("Note repeat",selection:$session.noteRepeat){Text("Off").tag(NoteRepeat.Rate?.none);Text(verbatim:"1/8").tag(Optional(NoteRepeat.Rate.eighth));Text(verbatim:"1/16").tag(Optional(NoteRepeat.Rate.sixteenth));Text(verbatim:"1/32").tag(Optional(NoteRepeat.Rate.thirtySecond));Text(verbatim:NoteRepeat.Rate.eighthTriplet.fullName).tag(Optional(NoteRepeat.Rate.eighthTriplet));Text(verbatim:NoteRepeat.Rate.sixteenthTriplet.fullName).tag(Optional(NoteRepeat.Rate.sixteenthTriplet))};Picker("Lesson",selection:$lessonID){Text("No lesson").tag("");if let task=session.project.assignment{Text(verbatim:"★ "+task.title).tag("assignment")};ForEach(DrumLesson.library){lesson in Text(LocalizedStringKey(lesson.title)).tag(lesson.id)}};Button("Keep the last 4 bars I played"){_ = session.keepRecentHits(bars:4)}.disabled(session.recording || session.armed);Button("Rhythm trainer",systemImage:"metronome"){session.presentEditor(.rhythmTrainer)}.accessibilityIdentifier("trainer.open")}label:{Image(systemName:"slider.horizontal.3").foregroundStyle(Color.muted).frame(width:44,height:44).background(Color.raised.opacity(0.45),in:RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))}.accessibilityLabel("Drum recording options").disabled(session.performance.contextActive)
    }
    // Luz: the shared segments (sliding puck, tick) instead of a hand-made switch.
    @ViewBuilder private var editorMode:some View {
        if hasScaleMap{
            StudioSegments(title:"Editor",selection:surface,options:[(0,"Pads"),(1,"Steps"),(2,"Scale")],identifier:"jam.surface").frame(width:dynamicType.isAccessibilitySize ? 300:210)
        }else{
            StudioSegments(title:"Editor",selection:$steps,options:[(false,"Pads"),(true,"Steps")]).frame(width:dynamicType.isAccessibilitySize ? 220:146)
        }
    }
    /// 57: Pads · Steps · Scale as one choice.
    private var surface:Binding<Int>{Binding(get:{steps ? 1:(scaleMap ? 2:0)},set:{value in steps = value == 1;scaleMap = value == 2})}
    private var recordingStatus:some View{HStack(spacing:9){Image(systemName:session.armed ? "record.circle":"record.circle.fill").font(.caption);Text(LocalizedStringKey(session.armed ? "Count-in · get ready":"Recording drums · tap Record to finish")).font(.caption.weight(.medium));Spacer(minLength:0);if session.recording{JamUndoPassButton(session:session)}}.foregroundStyle(Color.record).padding(10).background(Color.record.opacity(0.08),in:RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))}
    private var recordingGuide:some View {VStack(alignment:.leading,spacing:0){
        Button{withAnimation(Luz.Motion.morph){showGuide.toggle()}}label:{HStack(spacing:10){Image(systemName:session.overdub ? "square.stack.3d.up":"arrow.triangle.2.circlepath").font(.system(size:16,weight:.medium)).foregroundStyle(Color.drums).frame(width:28);SmallHeading(text:"RECORD MODE");Spacer(minLength:4);Text(LocalizedStringKey(session.overdub ? "Overdub":"Replace")).font(.caption.weight(.semibold)).foregroundStyle(Color.studioText);Image(systemName:showGuide ? "chevron.up":"chevron.down").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.muted)}.frame(minHeight:52)}.buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Recording guide").accessibilityValue(LocalizedStringKey(showGuide ? "Expanded":"Collapsed")).accessibilityIdentifier("jam.recording-guide")
        if showGuide{VStack(alignment:.leading,spacing:8){
            Text("Play something only you would.")
            Text(LocalizedStringKey(session.overdub ? "Build your beat, layer by layer.":"A new take. Your last one is undoable."))
            Toggle("Count-in",isOn:$session.countIn).frame(minHeight:44).disabled(session.performance.contextActive)
            Toggle("Overdub",isOn:$session.overdub).frame(minHeight:44).disabled(session.performance.contextActive)
        }.font(.caption).foregroundStyle(Color.muted).padding(.bottom,12)}
    }.padding(.horizontal,12).modifier(StudioSurface()).overlay(alignment:.leading){RoundedRectangle(cornerRadius:2,style:.continuous).fill(session.recording || session.armed ? Color.record:Color.drums.opacity(0.65)).frame(width:3).padding(.vertical,14).allowsHitTesting(false)}}
    private var compactJam:some View {VStack(spacing:8){
        if dynamicType.isAccessibilitySize{
            HStack{Text("Pocket kit").font(.headline);Spacer();compactOptions}
            HStack(spacing:10){soundControl;InstrumentKeyboardButton(session: session, compact: true);editorMode}
        }else{
            HStack(spacing:10){Text("Pocket kit").font(.headline);soundControl;InstrumentKeyboardButton(session: session, compact: true);Spacer(minLength:0);DrumLayersMenu(session:session,pattern:drumPattern);editorMode;compactOptions}
        }
        if focusedClip != nil{clipFocus}
        if steps{ScrollView{stepEditor.disabled(session.performance.contextActive)}}else if scaleMap && hasScaleMap{JamScaleSurface(session:session,height:200)}else if dynamicType.isAccessibilitySize{accessiblePads}else{padGrid(height:200).disabled(session.performance.replaying)}
    }.padding(.horizontal,12).padding(.bottom,8).modifier(ScrollableForLargeType())}
    private var compactOptions:some View{
        Menu{
                Picker("Quantize",selection:$session.quantize){ForEach(Quantize.menu,id:\.rawValue){value in Text(LocalizedStringKey(value.label)).tag(value)}}
                Toggle("Count-in",isOn:$session.countIn);Toggle("Overdub",isOn:$session.overdub)
                Toggle("Metronome",isOn:Binding(get:{session.metronome},set:{session.metronome=$0;session.audio.metronome($0)}))
                Picker("Loop length",selection:Binding(get:{session.loopBars},set:{session.setLoop(bars:$0,enabled:true)})){ForEach(session.loopLengthOptions,id:\.self){bars in Text("\(bars) bars").tag(bars)}}.disabled(session.performance.contextActive)
                if hasBeat{Button("Groove…",systemImage:"waveform.path"){session.presentEditor(.drumTouch)}.disabled(session.grooveLocked).accessibilityIdentifier("jam.groove.menu")}
        }label:{Image(systemName:"slider.horizontal.3").foregroundStyle(Color.muted).frame(width:44,height:44).background(Color.raised.opacity(0.45),in:RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))}.accessibilityLabel("Drum recording options")
    }
    @ViewBuilder private var soundControl:some View{
        if let drums=session.displayProject.tracks.first(where:{$0.role == .drums}){
            TrackSoundButton(session:session,trackID:drums.id,compact:verticalSize == .compact)
                .padding(4)
                .background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
                .overlay{RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous).strokeBorder(Color.drums.opacity(0.28),lineWidth:0.7).allowsHitTesting(false)}
        }
    }
    private var accessiblePads:some View {ScrollView{
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){ForEach(0..<16,id:\.self){pad in
            Button{session.hit(pad)}label:{HStack(spacing:10){Text(String(format:"%02d",pad+1)).font(.caption.monospaced()).foregroundStyle(Color.drums).accessibilityHidden(true);Text(LocalizedStringKey(Compiler.padNames[pad])).font(.headline);Spacer(minLength:0)}.frame(maxWidth:.infinity,minHeight:72).padding(12).background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous)).overlay{RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous).strokeBorder(Color.drums.opacity(0.3),lineWidth:0.8)}}.buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.studioText).accessibilityIdentifier("jam.pad.\(pad)")
        }}
    }.frame(minHeight:240).disabled(session.performance.replaying)}
    /// I25 · I27: set a lit step's chance or ratchet (one Undo).
    private func adjustStep(pad:Int,tick:Int,change:DrumLanesView.StepAdjust){
        guard let id=drumPattern?.id else{return}
        session.edit{p in
            guard let i=p.patterns.firstIndex(where:{$0.id==id}),let e=p.patterns[i].drums.firstIndex(where:{$0.pad==pad && $0.tick==tick})else{return}
            switch change{case .chance(let value):p.patterns[i].drums[e].probability=value;case .ratchet(let value):p.patterns[i].drums[e].ratchet=value}
        }
        Luz.Haptics.selection()
    }
    /// U40: a left-handed player gets the pads mirrored (pad 1 on the right).
    @AppStorage("studio.leftHanded") private var leftHanded = false
    private func padGrid(height:CGFloat)->some View {padGridBody(height:height).environment(\.layoutDirection,leftHanded ? .rightToLeft:.leftToRight)}
    private func padGridBody(height:CGFloat)->some View {
        GeometryReader{geo in
            let side=max(44,min((geo.size.width-24)/4,(geo.size.height-24)/4))
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:8){ForEach(0..<16,id:\.self){pad in
                JamPad(pad:pad,pressed:pressed.contains(pad),compact:height<280,intensity:Double(padVelocity[pad] ?? 100)/127,lights:lights)
                    .frame(maxWidth:.infinity,alignment:.leading).frame(height:side).contentShape(Rectangle())
                    .accessibilityHidden(true)
            }}.frame(maxHeight:.infinity,alignment:.center)
                .overlay{PadTouchSurface(enabled:scenePhase == .active && !session.performance.replaying,trace:session.runtimeTraceEnabled,velocityFromTouch:session.padVelocityFromTouch,haptics:padHaptics,onHit:{pad,time,velocity in padVelocity[pad]=velocity ?? 100;return session.hit(pad,touchTime:time,velocity:velocity)},onHeld:{pressed=$0;session.padsHeld($0)})}
        }.frame(height:height)
    }
    private var focusedClip:Clip?{guard let id=session.drumClipID else{return nil};return session.displayProject.tracks.first{$0.role == .drums}?.clips.first{$0.id==id}}
    private var clipFocus:some View{HStack(spacing:8){Text("Editing this drum clip's source pattern. Repeats share these steps.").font(.caption).foregroundStyle(Color.muted);Spacer(minLength:0);Button("Whole section"){session.drumClipID=nil;session.sync()}.font(.caption).frame(minHeight:44)}.accessibilityIdentifier("jam.clip-focus")}
    /// Song tick where the edited drum clip starts (its pattern's step 1).
    var drumClipStart: Int {
        guard let t=session.displayProject.tracks.first(where:{$0.role == .drums}),let c=focusedClip ?? t.clips.first(where:{$0.start<=session.section.start && $0.start+$0.length>session.section.start})else{return 0}
        return c.start-c.offset
    }
    var drumPattern: Pattern? {
        guard let t=session.displayProject.tracks.first(where:{$0.role == .drums}),let c=focusedClip ?? t.clips.first(where:{$0.start<=session.section.start && $0.start+$0.length>session.section.start})else{return nil}
        return session.displayProject.patterns.first(where:{$0.id==c.patternID})
    }
    var stepEditor: some View {
        VStack(spacing:16){
            HStack{Menu{ForEach(0..<16,id:\.self){i in Button(LocalizedStringKey(Compiler.padNames[i])){selectedPad=i}}}label:{Label(LocalizedStringKey(Compiler.padNames[selectedPad]),systemImage:"waveform").font(.subheadline.weight(.semibold)).foregroundStyle(Color.drums).frame(minHeight:44)};Spacer();Menu{ForEach(StepDivision.allCases){division in Button{stepDivisionRaw=division.rawValue}label:{if division==stepDivision{Label(division.fullName,systemImage:"checkmark")}else{Text(verbatim:division.fullName)}}}}label:{Text(verbatim:stepDivision.title).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Color.drums).frame(minWidth:52,minHeight:44)}.accessibilityLabel("Step size").accessibilityValue(Text(verbatim:stepDivision.fullName)).accessibilityIdentifier("jam.step-division");Picker("Bar",selection:$stepBar){ForEach(0..<(drumPattern?.length ?? barTicks)/barTicks,id:\.self){i in Text("Bar \(i+1)").tag(i)}}.frame(width:dynamicType.isAccessibilitySize ? 150:110)}
            Picker("Step view",selection:$lanes){Text("Lanes").tag(true);Text("One pad").tag(false)}.pickerStyle(.segmented).accessibilityIdentifier("jam.step-view")
            stepModePicker
            if lanes{DrumLanesView(pattern:drumPattern,bar:stepBar,selectedPad:$selectedPad,audio:session.audio,origin:drumClipStart,mutedPads:Set(session.displayProject.tracks.first{$0.role == .drums}?.mutedPads ?? []),toggle:{pad,tick in toggleStep(tick,pad:pad)},adjust:{pad,tick,change in adjustStep(pad:pad,tick:tick,change:change)},mode:stepMode,edit:{pad,tick,change in editStep(pad:pad,tick:tick,change:change)},defaultVelocity:Int(velocity),division:stepDivision,padLabels:KitPads.labels(for:session.displayProject.tracks.first{$0.role == .drums}),ownPads:KitPads.own(for:session.displayProject.tracks.first{$0.role == .drums})).transition(Luz.Transition.replace(reduceMotion))}else{singlePadSteps.transition(Luz.Transition.replace(reduceMotion))}
            VStack(alignment:.leading,spacing:8){HStack{SmallHeading(text:"VELOCITY");Spacer();Text(String(Int(velocity))).font(.system(.caption, design: .monospaced)).foregroundStyle(Color.drums).monospacedDigit()};SteadySlider($velocity,in:1...127,step:1).tint(.drums);Button("Apply velocity to this bar"){guard let id=drumPattern?.id else{return};session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==id}){for n in p.patterns[i].drums.indices where p.patterns[i].drums[n].pad==selectedPad && p.patterns[i].drums[n].tick/barTicks==stepBar{p.patterns[i].drums[n].velocity=Int(velocity)}}}}.font(.caption).frame(minHeight:44)}
        }.animation(reduceMotion ? .easeOut(duration:0.15):Luz.Motion.morph,value:lanes).padding(14).modifier(StudioSurface())
    }
    private var singlePadSteps:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:min(8,max(3,stepDivision.perBeat == 2 ? 4:stepDivision.perBeat))),spacing:10){ForEach(0..<stepDivision.steps,id:\.self){step in
                let tick=stepDivision.tick(bar:stepBar,step:step)
                let hit=drumPattern?.drums.first(where:{$0.pad==selectedPad && $0.tick==tick})
                let exists=hit != nil
                Button{tapStep(tick,pad:selectedPad,hit:hit);Luz.Haptics.selection()}label:{VStack(spacing:9){Text(String(step+1)).font(StudioTypography.index)
                    // 66 · J: a lit step shows its level as a bar's height and, in a value mode, the value itself.
                    ZStack(alignment:.bottom){RoundedRectangle(cornerRadius:3,style:.continuous).fill(exists ? Color.ink.opacity(0.55):Color.drums.opacity(0.35))
                        if let hit{RoundedRectangle(cornerRadius:2,style:.continuous).fill(Color.ink.opacity(0.8)).frame(width:6,height:max(4,26*CGFloat(hit.velocity)/127))}
                        if let value=StepEditing.shortValue(hit,mode:stepMode){Text(verbatim:value).font(.system(size:11,weight:.bold)).foregroundStyle(Color.studioText).lineLimit(1).minimumScaleFactor(0.7).frame(maxHeight:.infinity)}
                    }.frame(height:26)}.foregroundStyle(exists ? Color.ink:Color.muted).padding(8).frame(height:61)
                    // Luz lit step: an active step glows in the drum colour; every fourth step marks the beat.
                    .litInstrument(.drums,isDown:exists,radius:Luz.Radius.cell,intensity:step%stepDivision.perBeat==0 ? 1:0.75)
                    .overlay{StepPlayhead(audio:session.audio,tick:tick,origin:drumClipStart,length:drumPattern?.length ?? barTicks,unit:stepDivision.ticks)}}.buttonStyle(StudioQuietButtonStyle(plate:false)).accessibilityLabel("Step \(step+1)")
                    .accessibilityValue(stepMode == .onOff ? Text(LocalizedStringKey(exists ? "On":"Off")):Text(verbatim:StepEditing.spokenValue(hit,mode:stepMode)))
                    .modifier(StepValueActions(mode:stepMode,hit:hit,defaultVelocity:Int(velocity)){change in editStep(pad:selectedPad,tick:tick,change:change)})
                    .accessibilityIdentifier("jam.step.\(step)")
            }}
    }
    /// 66 · J: the picker over the steps; at accessibility sizes a menu, so the four names stay whole.
    @ViewBuilder private var stepModePicker:some View {
        let picker=Picker(selection:$stepModeRaw){ForEach(StepEditMode.allCases){mode in Text(verbatim:mode.title).tag(mode.rawValue)}}label:{Text(verbatim:AccessCopy.text("Tap edits"))}
        if dynamicType.isAccessibilitySize{picker.pickerStyle(.menu).frame(minHeight:44).accessibilityIdentifier("jam.step-mode")}
        else{picker.pickerStyle(.segmented).accessibilityIdentifier("jam.step-mode")}
    }
    /// A tap in the current mode: On/Off toggles as before; a value mode lights the step or moves its value on.
    private func tapStep(_ tick:Int,pad:Int,hit:DrumEvent?){
        if stepMode == .onOff{toggleStep(tick,pad:pad)}
        else{editStep(pad:pad,tick:tick,change:StepEditing.tapped(hit,mode:stepMode,defaultVelocity:Int(velocity)))}
    }
    /// 66 · J: writes a step's value (one undoable edit); a value written to an unlit step lights it.
    func editStep(pad:Int,tick:Int,change:StepEditing.Change){
        guard let id=drumPattern?.id else{return}
        session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==id}){StepEditing.apply(change,pad:pad,tick:tick,in:&p.patterns[i])}}
    }
    func toggleStep(_ tick: Int,pad:Int?=nil){let selectedPad=pad ?? self.selectedPad;guard let pattern=drumPattern else{return};session.edit{p in guard let i=p.patterns.firstIndex(where:{$0.id==pattern.id})else{return};if p.patterns[i].drums.contains(where:{$0.pad==selectedPad && $0.tick==tick}){p.patterns[i].drums.removeAll(where:{$0.pad==selectedPad && $0.tick==tick});DrumTakes.pruneEmpty(&p.patterns[i])}else{p.patterns[i].drums.append(DrumEvent(tick:tick,pad:selectedPad,velocity:Int(velocity)))}}}
}

// MARK: - 61 · I: Jam on the iPad shell (design §4.4)

/// Solid like the iPhone's Jam (no glass, no blur). Regular windows: the pads (120 pt, 132 from a 1,000 pt canvas)
/// centred, the steps or the scale surface across the width below. Wide windows: two columns, the pads always on the
/// left, the 16 steps (or the scale surface) and the drum layers on the right. The pads keep the touch surface's
/// 8 pt gap and never grow past 132 pt; no hover on pads or steps (they are instruments).
extension JamView {
    var tabletJam:some View {
        GeometryReader{geometry in
            let side=CGFloat(TabletLayout.jamPadSide(layout:tablet.layout,canvasWidth:Double(geometry.size.width)) ?? 120)
            ScrollView(.vertical){
                if tablet.layout.jamTwoColumns{wideJam(side:side)}else{regularTabletJam(side:side)}
            }.scrollDisabled(!pressed.isEmpty)
        }.ignoresSafeArea(.keyboard)
    }
    private func regularTabletJam(side:CGFloat)->some View {
        VStack(spacing:14){
            tabletControls
            tabletPads(side:side)
            tabletRegularSurface
            tabletPadNote
            tabletExtras
            DrumLayersView(session:session,pattern:drumPattern,bar:steps ? stepBar:nil)
            tabletLesson
        }.padding(.horizontal,18).padding(.bottom,16)
    }
    private func wideJam(side:CGFloat)->some View {
        VStack(spacing:14){
            tabletControls
            HStack(alignment:.top,spacing:24){
                VStack(spacing:10){tabletPads(side:side);tabletPadNote}
                    .frame(width:CGFloat(TabletLayout.jamPadGridWidth(side:Double(side))))
                VStack(spacing:14){
                    tabletWideSurface
                    DrumLayersView(session:session,pattern:drumPattern,bar:stepBar)
                }.frame(maxWidth:.infinity)
            }
            tabletExtras
            tabletLesson
        }.padding(.horizontal,18).padding(.bottom,16)
    }
    /// The heading, the sound, the keyboard and the beat, the loop and timing controls and the take's status.
    private var tabletControls:some View {
        VStack(spacing:14){
            jamHeading.padding(.top,12)
            if focusedClip != nil{clipFocus}
            HStack(spacing:10){soundControl;InstrumentKeyboardButton(session:session,compact:true);JamBeatIndicator(session:session)}
            recordingControls
            if session.recording || session.armed{recordingStatus}
        }
    }
    @ViewBuilder private func tabletPads(side:CGFloat)->some View {
        let width=CGFloat(TabletLayout.jamPadGridWidth(side:Double(side)))
        if dynamicType.isAccessibilitySize{accessiblePads}
        else{
            padGrid(height:width).frame(width:width)
                .disabled(session.performance.replaying).allowsHitTesting(!session.performance.replaying)
                .frame(maxWidth:.infinity)
        }
    }
    /// Regular: Steps or Scale puts its surface under the pads.
    @ViewBuilder private var tabletRegularSurface:some View {
        if steps{stepEditor.disabled(session.performance.contextActive)}
        else if scaleMap && hasScaleMap{JamScaleSurface(session:session,height:312)}
    }
    /// Wide: the right column shows the steps, or the scale surface in Scale.
    @ViewBuilder private var tabletWideSurface:some View {
        if scaleMap && hasScaleMap{JamScaleSurface(session:session,height:312)}
        else{stepEditor.disabled(session.performance.contextActive)}
    }
    private var tabletPadNote:some View {
        HStack{Text("Touch to play · grid shapes the recording").font(.caption2).foregroundStyle(Color.muted);Spacer(minLength:4);RouteBadge(session:session)}
            .frame(maxWidth:.infinity,alignment:.leading)
    }
    @ViewBuilder private var tabletExtras:some View {
        recordingGuide
        BeatMachineEntry{session.presentEditor(.beatMachine)}.disabled(session.performance.contextActive || session.recording || session.armed)
        if hasBeat{GrooveEntry(session:session)}
        CoachTipBanner(tips:steps ? [.stepHold,.stepSize]:[.beatMachine])
        if (drumPattern?.drums.isEmpty ?? true) && !session.recording && !session.armed {
            EmptyStateCard(screen:"jam",symbol:"square.grid.2x2",message:"No beat yet. Record it on the pads or place hits on the steps.",actions:[
                .init(title:"Record",symbol:"record.circle"){session.record()},
                .init(title:"Steps",symbol:"square.grid.4x3.fill"){steps=true},
                .init(title:"Beat machine",symbol:"square.grid.4x3.fill"){session.presentEditor(.beatMachine)}
            ]).disabled(session.performance.contextActive)
        }
        if session.audio.wirelessOutput{Text("For tighter timing, use the speaker or wired headphones.").font(.caption2).foregroundStyle(Color.drums).frame(maxWidth:.infinity,alignment:.leading)}
    }
    @ViewBuilder private var tabletLesson:some View {
        if let lesson=lessonID=="assignment" ? session.project.assignment.map(DrumLesson.assignment):DrumLesson.library.first(where:{$0.id==lessonID}){
            DrumLessonPanel(lesson:lesson,played:drumPattern?.drums ?? [],bars:min(4,max(1,(drumPattern?.length ?? barTicks)/barTicks))){lessonID=""}
        }
    }
}

/// U37 · The pads that just sounded from the song (or a hit): they light up for a moment.
@MainActor @Observable private final class PadLights {
    private(set) var lit:Set<Int>=[]
    func flash(_ pads:Set<Int>,seconds:Double){
        lit.formUnion(pads)
        Task{try? await Task.sleep(for:.seconds(seconds));lit.subtract(pads)}
    }
    func clear(){lit=[]}
}

/// One pad with its light: only the pads are drawn again when the song hits one.
private struct JamPad:View {
    let pad:Int
    let pressed:Bool
    let compact:Bool
    let intensity:Double
    let lights:PadLights
    var body:some View {JamPadFace(pad:pad,isDown:pressed || lights.lit.contains(pad),compact:compact,intensity:intensity).equatable()}
}

/// Pure presentation: the shared native surface owns note onset and held contacts.
/// Equatable faces keep unchanged pads out of the contact-driven view work.
private struct JamPadFace:View,Equatable {
    let pad:Int
    let isDown:Bool
    let compact:Bool
    var intensity:Double=1
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(alignment:.top){
                Text(String(format:"%02d",pad+1)).font(StudioTypography.index).foregroundStyle(isDown ? Color.ink.opacity(0.72):Color.muted)
                Spacer(minLength:0)
                // Rest-state accent: the pad's colour at 35 %, full when played.
                Capsule().fill(isDown ? Color.ink.opacity(0.65):Color.drums.opacity(0.35)).frame(width:compact ? 12:18,height:3).padding(.top,3)
            }
            Spacer(minLength:4)
            Text(LocalizedStringKey(Compiler.padNames[pad])).font(StudioTypography.pad).lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(isDown ? Color.ink:Color.studioText)
        }
        .padding(compact ? 8:10)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
        // Luz instrument: opaque, raised; lit from inside in the drum colour on contact.
        .litInstrument(.drums,isDown:isDown,radius:compact ? Luz.Radius.cell:Luz.Radius.pad,intensity:max(0.35,intensity))
    }
}

private struct JamUtilitySurface:ViewModifier {
    func body(content:Content)->some View {
        content.font(.caption.weight(.semibold)).foregroundStyle(Color.studioText)
            .frame(minHeight:44).padding(.horizontal,12)
            .background(Color.raised.opacity(0.45),in:RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))
            .overlay{RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous).strokeBorder(Color.outline.opacity(0.6),lineWidth:0.6)}
    }
}

/// I06/I07: quantize strength and swing for recorded hits; the live sound is never delayed.
private struct QuantizeFeelMenu: View {
    @Bindable var session: Session
    var body: some View {
        Picker("Strength", selection: $session.quantizeStrength) {
            Text(verbatim: "100%").tag(1.0)
            Text(verbatim: "75%").tag(0.75)
            Text(verbatim: "50%").tag(0.5)
        }
        Picker("Swing", selection: $session.swing) {
            Text("Straight").tag(0.5)
            Text(verbatim: "54%").tag(0.54)
            Text(verbatim: "58%").tag(0.58)
            Text(verbatim: "62%").tag(0.62)
            Text("Triplet").tag(2.0 / 3.0)
        }
    }
}

/// I12: the lesson's grid and the score of the current drum clip against it.
private struct DrumLessonPanel: View {
    let lesson: DrumLesson
    let played: [DrumEvent]
    let bars: Int
    let close: () -> Void
    var body: some View {
        let score = lesson.score(played, bars: bars)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SmallHeading(text: "LESSON")
                Text(LocalizedStringKey(lesson.title)).font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                Button("Close lesson", action: close).font(.caption).frame(minHeight: 44)
            }
            ForEach(lesson.notation, id: \.self) { Text(verbatim: $0).font(.system(.caption, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7) }
            Text(String(format: NSLocalizedString("Record %d bars: %d%% · %d hit · %d missed · %d extra", comment: "Drum lesson score"), bars, score.accuracy, score.hit, score.missed, score.extra))
                .font(.caption.monospacedDigit()).foregroundStyle(score.accuracy >= 90 ? Color.mint : Color.muted)
                .accessibilityIdentifier("jam.lesson.score")
        }.padding(12).modifier(StudioSurface())
    }
}

/// Luz: a mint ring on the step that is playing. Only this tiny view reads the
/// 30 Hz transport tick, so the step grid itself does not re-render.
private struct StepPlayhead:View {
    let audio:AudioController
    let tick:Int
    let origin:Int
    let length:Int
    var unit=240
    var body:some View {
        let position=length>0 ? ((Int(audio.tick)-origin)%length+length)%length:0
        let playing=audio.playing && length>0 && position/unit==tick/unit
        RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).strokeBorder(Color.mint,lineWidth:1.5)
            .opacity(playing ? 1:0).allowsHitTesting(false).accessibilityHidden(true)
            .transaction{$0.animation=nil}
    }
}

/// Reads the transport tick in isolation from the rest of Jam.
/// 84: follows every recorded hit on its own; Jam with its menus is not drawn again for it.
private struct JamUndoPassButton:View {
    let session:Session
    var body:some View{Button{session.undoPass()}label:{Label("Undo pass",systemImage:"arrow.uturn.backward").font(.caption.weight(.semibold)).frame(minHeight:44)}.disabled(!session.canUndoPass).accessibilityIdentifier("jam.undo-pass")}
}
private struct JamBeatIndicator:View {
    @Bindable var session:Session
    var body:some View{
        let beat=session.armed && session.audio.countRemaining>0 ? max(0,4-Int(ceil(Double(session.audio.countRemaining)/session.audio.sampleRate*session.project.bpm/60))):Int(session.audio.tick/Double(ppq))%4
        return VStack(alignment:.leading,spacing:9){Text("Beat").font(.caption2.weight(.medium)).foregroundStyle(Color.muted);HStack(spacing:5){ForEach(0..<4,id:\.self){index in RoundedRectangle(cornerRadius:2,style:.continuous).fill(session.audio.playing && index==beat ? (session.armed ? Color.record:Color.mint):Color.outline).frame(width:index==0 ? 17:11,height:4)}}}.padding(.horizontal,12).frame(minHeight:64).background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous)).accessibilityElement(children:.ignore).accessibilityLabel("Beat").accessibilityValue(session.audio.playing ? String(beat+1):NSLocalizedString("Stopped",comment:"Transport"))
    }
}

/// U16 · Where the sound goes and how late it is (measured, or typical with "~").
/// 60: a 44 pt button that opens the latency lab (design §4.1).
struct RouteBadge: View {
    let session: Session
    var body: some View {
        let kind = session.routeKind, latency = session.routeLatencyDisplay
        Button { LatencyLabRoute.open(session) } label: {
            Label {
                Text(verbatim: (latency.measured ? "≈" : "~") + "\(latency.milliseconds) ms")
            } icon: { Image(systemName: kind.symbol) }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AudioRouteAdvice.warnsBeforeRecording(kind, measured: latency.measured ? Double(latency.milliseconds) : nil) ? Color.drums : Color.muted)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(Text(LocalizedStringKey(kind.title))), about \(latency.milliseconds) ms"))
        .accessibilityHint(LatencyCopy.text("Opens the latency check"))
        .accessibilityIdentifier("jam.route")
    }
}
