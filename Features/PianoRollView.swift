import SwiftUI
import UIKit
import MusicDomain

struct PianoRollView: View {
    @Bindable var session:Session
    @AppStorage("studio.pitchSpelling") private var spellingValue=PitchSpelling.automatic.rawValue
    private var spelling:PitchSpelling{PitchSpelling(rawValue:spellingValue) ?? .automatic}
    private func noteName(_ pitch:Int)->String{MusicalNotation.noteName(pitch,keyRoot:session.project.keyRoot,minor:session.project.minor,spelling:spelling)}
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss
    /// U64: the selected note lives in the session, so rotation or a re-layout never drops it.
    private var selected:UUID?{get{session.selectedNoteID}nonmutating set{session.selectedNoteID=newValue}}
    @State private var clipboard:NoteEvent?
    @State private var snap=240
    @State private var barWidth:CGFloat=240
    @State private var rollViewport = CGRect.zero
    @State private var renderedWidth: CGFloat = 0
    private static let measureZoom = ProcessInfo.processInfo.arguments.contains("--measure-piano-zoom")
    @State private var lowPitch=60
    /// 66 · J: rows shown — every key, the key's scale (and any note off it) or only the pitches in use.
    @AppStorage("notes.fold") private var foldRaw=PianoRollFold.all.rawValue
    private var fold:PianoRollFold{PianoRollFold(rawValue:foldRaw) ?? .all}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The rows of the roll for `pattern` (two octaves from `lowPitch`, folded).
    private func rows(_ pattern:Pattern?)->PianoRollRows{fold.rows(low:lowPitch,notes:pattern?.notes ?? [],scale:keyScale)}
    @State private var listMode=false
    @State private var renaming=false
    @State private var trackName=""
    @State private var original:AudioAssetRecord?
    @State private var showTrackActions=false
    @State private var pendingTrackRename=false
    @State private var pendingOriginal:AudioAssetRecord?
    @State private var noteDragging=false
    var track:Track?{session.project.tracks.first{$0.id==session.noteTrackID && $0.role == .melody} ?? session.project.tracks.first{$0.role == .melody}}
    var clip:Clip?{guard let track else{return nil};if let id=session.noteClipID,let selected=track.clips.first(where:{$0.id==id}){return selected};return track.clips.first{$0.start<=session.section.start && $0.start+$0.length>session.section.start}}
    var pattern:Pattern?{guard let clip else{return nil};return session.project.patterns.first{$0.id==clip.patternID}}
    var sourceRecord:AudioAssetRecord?{guard let id=clip?.sourceAssetID else{return nil};return session.project.audioAssets?.first{$0.id==id}}
    var note:NoteEvent?{pattern?.notes?.first{$0.id==selected}}
    @AppStorage("notes.ghost") private var showGhost = true
    /// 60 · Syllables under the notes (design §6.2), a row below the roll.
    @AppStorage("notes.syllables") private var showSyllables = false
    /// I26: the other melodic parts in the same bars, drawn faintly behind the notes.
    /// Both overlays are memoised per project revision, clip and track: a drag or a zoom draws the
    /// roll many times a second and must not recompile the project each time. (84: the playhead and
    /// the chord sounding now read the engine in views of their own, `RollPlayhead` and `RollChordNow`.)
    @State private var overlays = RollOverlayCache()
    func ghostNotes(for pattern:Pattern)->[NoteEvent]{
        overlays.ghost(key:overlayKey(pattern)){ computeGhostNotes(for:pattern) }
    }
    func chordTones(for pattern:Pattern)->[ChordSpan]{
        overlays.tones(key:overlayKey(pattern)){ computeChordTones(for:pattern) }
    }
    private func overlayKey(_ pattern:Pattern)->RollOverlayCache.Key {
        .init(projectID:session.project.id,revision:session.project.revision,pattern:pattern.id,clip:clip?.id,track:track?.id,ghost:showGhost)
    }
    private func computeGhostNotes(for pattern:Pattern)->[NoteEvent]{
        guard showGhost,let clip,clip.offset==0,clip.length==pattern.length,let index=session.project.tracks.firstIndex(where:{$0.id==track?.id}) else{return []}
        return Compiler.notes(session.project,range:clip.start..<(clip.start+clip.length))
            .filter{$0.pad<0 && $0.track != index && session.project.tracks[$0.track].role != .drums}
            .prefix(2048).map{NoteEvent(tick:$0.tick,duration:$0.duration,pitch:$0.pitch,velocity:$0.velocity)}
    }
    /// I29: chord tones under the pattern, when the clip plays its pattern once from the start.
    /// F9: the same spans tint the chord's rows (root strongest) behind the notes.
    private func computeChordTones(for pattern:Pattern)->[ChordSpan]{
        guard let clip,clip.offset==0,clip.length==pattern.length else{return []}
        let spans=ChordTones.spans(in:clip.start..<(clip.start+clip.length),of:chordTimeline)
        return spans.map{(span:ChordTones.Span)->ChordSpan in
            let classes=ChordTones.pitchClasses(span.chord)
            return ChordSpan(range:span.range,root:classes.root,tones:classes.tones)
        }
    }
    /// F9: the harmony track on the song timeline, memoised per project revision.
    private var chordTimeline:[ChordTones.Span]{
        overlays.timeline(projectID:session.project.id,revision:session.project.revision){ChordTones.timeline(session.project)}
    }
    @State private var firstVisibleBar=0
    /// F9: the song tick "Now" reads while nothing plays: the selected note, else the first bar in view of the roll.
    private var restingTick:Int{
        guard let clip else{return session.section.start}
        return songTick(note?.tick ?? firstVisibleBar*barTicks,in:clip)
    }
    private func songTick(_ patternTick:Int,in clip:Clip)->Int{
        let length=pattern?.length ?? clip.length
        guard length>0,clip.length>0 else{return clip.start}
        let local=((patternTick-clip.offset)%length+length)%length
        return clip.start+min(local,clip.length-1)
    }
    /// The visible pitch range and, under it, the chord sounding now (F9).
    private func rollHeaderCenter(_ rows:PianoRollRows)->some View{
        VStack(spacing:1){
            Text("\(noteName(rows.lowest)) – \(noteName(rows.highest))").font(.caption.monospaced()).foregroundStyle(Color.muted)
            RollChordNow(audio:session.audio,restingTick:restingTick,timeline:chordTimeline,keyRoot:session.project.keyRoot,minor:session.project.minor,spelling:spelling,spellingValue:spellingValue,overlays:overlays)
        }
    }
    /// F9: scale tones of the song key, faintly tinted across the whole roll.
    private var keyScale:Set<Int>{ChordTones.scale(keyRoot:session.project.keyRoot,minor:session.project.minor)}
    var body:some View {
        NavigationStack {
            VStack(spacing:12){
                controls.padding(.horizontal,16)
                if let clip,let pattern,clip.offset != 0 || clip.length != pattern.length{Text("Editing the source pattern updates every loop of this clip.").font(.caption).foregroundStyle(Color.muted).padding(.horizontal,16)}
                if let pattern {
                    // U12: an empty part offers ways to start right above the roll.
                    if (pattern.notes ?? []).isEmpty {
                        EmptyStateCard(screen:"notes",symbol:"music.note",message:"No notes yet. Hum the melody, play it on the keyboard (top left), or tap the grid to draw a note.",actions:[
                            .init(title:"Hum to MIDI",symbol:"mic"){session.sheet = .voice}
                        ],compact:true).padding(.horizontal,16)
                    }
                    if listMode {eventList(pattern).frame(height:dynamicType.isAccessibilitySize ? 280:nil)} else {roll(pattern)}
                    if showSyllables {PianoSyllableRow(session:session,patternID:pattern.id).padding(.horizontal,16)}
                    if let note {NoteInspector(session:session,patternID:pattern.id,note:note,snap:snap,spelling:spelling)
                        .transition(reduceMotion ? AnyTransition.opacity:AnyTransition.move(edge:.bottom).combined(with:.opacity))}
                    editBar(pattern).padding(.horizontal,16)
                    NoteToolsMenu(session:session,patternID:pattern.id,selected:selected).padding(.horizontal,16)
                } else {LuzEmptyState(symbol:"pianokeys",title:"Add a melody track",detail:"Write a melody above your harmony.").padding(.horizontal,16)
                    // 84: it fills the sheet; without it the controls and the footer hung together in the middle.
                    .frame(maxHeight:dynamicType.isAccessibilitySize ? nil:.infinity)}
                HStack(spacing:4){IconButton(symbol:"arrow.uturn.backward",label:"Undo"){session.undo()}.disabled(!session.history.canUndo).accessibilityIdentifier("notes.undo");IconButton(symbol:"arrow.uturn.forward",label:"Redo"){session.redo()}.disabled(!session.history.canRedo).accessibilityIdentifier("notes.redo");Spacer();Text(LocalizedStringKey(session.audio.playing ? "PLAYING":"STOPPED")).font(.caption.monospaced()).foregroundStyle(Color.muted).accessibilityIdentifier("notes.status");IconButton(symbol:session.audio.playing ? "stop.fill":"play.fill",label:session.audio.playing ? "Stop":"Play",color:.mint){session.togglePlay()}.accessibilityIdentifier("notes.play")}.padding(.horizontal,12).overlay(alignment:.top){Rectangle().fill(Color.outline.opacity(0.5)).frame(height:0.5)}
            }.padding(.top,12).padding(.bottom,8).background(Color.ink).modifier(ScrollableForLargeType())
            .navigationTitle("Piano roll").navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: every note edit is one step of the roll's own Undo and Redo, so nothing waits for a
            // confirmation: one Close on the leading side, the keyboard on the trailing side.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "pianoroll.close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    InstrumentKeyboardButton(session: session, trackID: track?.id, clipID: clip?.id)
                }
            }
        }.tint(.mint).alert("Rename track",isPresented:$renaming){TextField("Track name",text:$trackName);Button("Save"){if let id=track?.id{let name=String(trackName.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40));if !name.isEmpty{session.edit{p in if let i=p.tracks.firstIndex(where:{$0.id==id}){p.tracks[i].name=name}}}}};Button("Cancel",role:.cancel){}}
        .onChange(of:dynamicType,initial:true){_,size in if size.isAccessibilitySize || UIAccessibility.isVoiceOverRunning{listMode=true}}
        .onAppear{StudioSignposts.endPianoRoll()}
        .onChange(of:session.noteTrackID){_,_ in selected=nil}
        .onChange(of:session.noteClipID){_,_ in selected=nil}
        .sheet(item:$original){record in SourceRecordingView(session:session,record:record)}
        .sheet(isPresented:$showTrackActions,onDismiss:finishTrackAction){trackActions}
        .onChange(of:session.selectedSection){_,_ in selected=nil}
    }
    var controls:some View {
        VStack(spacing:10){
            if dynamicType.isAccessibilitySize {
                VStack(alignment:.leading,spacing:10){
                    trackControl.frame(maxWidth:.infinity,alignment:.leading)
                    sectionControl.frame(maxWidth:.infinity,alignment:.leading)
                }
            }else{
                HStack{trackControl;Spacer(minLength:6);sectionControl}
            }
            HStack(spacing:12){StudioSegments(title:"Snap",selection:$snap,options:[(240,"1/16"),(480,"1/8"),(960,"1/4")])
                if !listMode{foldMenu}
                Button{listMode.toggle()}label:{Image(systemName:listMode ? "pianokeys":"list.bullet").frame(width:44,height:44)}.accessibilityLabel(LocalizedStringKey(listMode ? "Show piano roll":"Show note list"))}
        }
    }
    /// 66 · J: «Все / Лад / Используемые» (All / Scale / In use).
    private var foldMenu:some View {
        Menu{
            ForEach(PianoRollFold.allCases){mode in
                Button{foldRaw=mode.rawValue}label:{if mode==fold{Label(mode.title,systemImage:"checkmark")}else{Text(verbatim:mode.title)}}
                    .accessibilityIdentifier("notes.fold.\(mode.rawValue)")
            }
        }label:{Image(systemName:fold == .all ? "pianokeys":"rectangle.compress.vertical").frame(width:44,height:44)}
            .accessibilityLabel(Text(verbatim:AccessCopy.text("Rows")))
            .accessibilityValue(Text(verbatim:fold.title))
            .accessibilityShowsLargeContentViewer{Label(fold.title,systemImage:"rectangle.compress.vertical")}
            .accessibilityIdentifier("notes.fold")
    }
    private var trackControl:some View {
        Button{showTrackActions=true}label:{
            HStack(spacing:8){
                Image(systemName:"pianokeys").font(.system(.body, weight: .medium)).foregroundStyle(Color.mint)
                Text(track?.displayName ?? NSLocalizedString("Add melody",comment:"Track menu"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                    .lineLimit(dynamicType.isAccessibilitySize ? nil:1).fixedSize(horizontal:false,vertical:dynamicType.isAccessibilitySize)
                Image(systemName:"chevron.down").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.muted)
            }.frame(minHeight:44)
        }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("notes.tracks")
    }
    private var sectionControl:some View {
        Picker("Section",selection:Binding(get:{session.section.id},set:{id in if let s=session.project.sections.first(where:{$0.id==id}){session.noteClipID=nil;session.select(s)}})){ForEach(session.project.sections){s in Text(s.name).tag(s.id)}}.pickerStyle(.menu).accessibilityIdentifier("notes.section")
    }
    private var trackActions:some View {NavigationStack{List{
        ForEach(session.project.tracks.filter{$0.role == .melody}){track in
            Button{session.noteTrackID=track.id;session.noteClipID=nil;showTrackActions=false}label:{HStack{Text(track.displayName);Spacer();if track.id==session.noteTrackID{Image(systemName:"checkmark")}}}.accessibilityIdentifier("notes.track.select.\(track.id)")
        }
        // 60 · Harmony voices of vocal tracks: amber notes that sing in the singer's voice (design §3.3).
        HarmonyTrackRows(session:session)
        Button("Add melody",systemImage:"plus"){session.addMelody();showTrackActions=false}.disabled(session.project.tracks.count>=8).accessibilityIdentifier("notes.track.add")
        if let sourceRecord{Button("Original voice",systemImage:"waveform"){pendingOriginal=sourceRecord;showTrackActions=false}.accessibilityIdentifier("notes.track.source")}
        if let track {
            if dynamicType.isAccessibilitySize {TrackSoundButton(session:session,trackID:track.id)}
            // 60 · G (Voice 2.0): the guide singer sings this melody's words instead of "oo" (design §21.4).
            if track.role == .melody {GuideVoiceToggle(session:session,trackID:track.id,identifier:"notes.track.guide-voice")}
            // U30 menu: melody track — Rename · Duplicate · … · Delete (last, red).
            Button("Rename track",systemImage:"pencil"){pendingTrackRename=true;showTrackActions=false}.accessibilityIdentifier("notes.track.rename")
            Button("Duplicate track",systemImage:"plus.square.on.square"){session.duplicateMelody(track.id);showTrackActions=false}.disabled(session.project.tracks.count>=8).accessibilityIdentifier("notes.track.duplicate")
            Button("Delete track",systemImage:"trash",role:.destructive){session.deleteMelody(track.id);showTrackActions=false}.accessibilityIdentifier("notes.track.delete")
            // U30 end
        }
    }.environment(\.defaultMinListRowHeight,52).navigationTitle("Track").navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){showTrackActions=false}}}}
        .presentationDetents([.large]).tint(.mint)
    }
    private func finishTrackAction(){
        if pendingTrackRename,let track{trackName=track.displayName;renaming=true}
        if let pendingOriginal{original=pendingOriginal}
        pendingTrackRename=false;pendingOriginal=nil
    }
    func roll(_ p:Pattern)->some View {
        let rows=self.rows(p)
        return VStack(spacing:0){
            // 66 · J: In use shows every used pitch, so the octave buttons have nothing to move.
            HStack{Button{lowPitch=max(0,lowPitch-12)}label:{Label("Octave",systemImage:"minus").frame(minHeight:44)}.disabled(lowPitch==0 || fold == .inUse);Spacer(minLength:4);rollHeaderCenter(rows);Spacer(minLength:4);Button{lowPitch=min(104,lowPitch+12)}label:{Image(systemName:"plus").frame(width:44,height:44)}.disabled(lowPitch==104 || fold == .inUse)}.padding(.horizontal,16)
            PianoRollViewport(bars: CGFloat(p.length)/CGFloat(barTicks), barWidth: $barWidth, contentHeight: CGFloat(rows.height),
                              editing: noteDragging, focus: focusRect, measure: Self.measureZoom ? { width, visible in
                renderedWidth = width; rollViewport = visible
            } : nil, visibleBar: { bar in
                if firstVisibleBar != bar { firstVisibleBar = bar }
            }) {
                HStack(spacing:0){
                    VStack(spacing:0){Color.raised.frame(height:24);ForEach(rows.pitches,id:\.self){pitch in Button{preview(pitch)}label:{
                        Text(noteName(pitch)).font(.system(size:11,weight:pitch%12==0 ? .bold:.medium,design:.monospaced))
                            .foregroundStyle(isBlack(pitch) ? Color.keyboardIvory:Color.keyboardGraphite)
                            .frame(width:48,height:CGFloat(rows.rowHeight)).background(isBlack(pitch) ? Color.keyboardGraphite:Color.keyboardIvory)
                            .overlay(alignment:.bottom){Rectangle().fill(Color.ink.opacity(0.2)).frame(height:0.5)}
                            .overlay(alignment:.trailing){Rectangle().fill(Color.outline).frame(width:0.5)}
                    }.buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Preview \(noteName(pitch))")
                        .accessibilityShowsLargeContentViewer{Text(verbatim:noteName(pitch))}}}
                    VStack(spacing:0){
                        HStack(spacing:0){ForEach(0..<p.length/barTicks,id:\.self){bar in
                            HStack(spacing:5){Rectangle().fill(Color.muted).frame(width:1,height:8);Text(String(format:"%02d",bar+1)).font(.system(.caption2,design:.monospaced,weight:.semibold));Spacer(minLength:0)}
                                .frame(width:barWidth,alignment:.leading)
                                .accessibilityShowsLargeContentViewer{Text(verbatim:String(bar+1))}
                        }}.foregroundStyle(Color.muted).frame(height:24).background(Color.raised)
                            .overlay(alignment:.bottom){Rectangle().fill(Color.outline).frame(height:0.5)}
                        RollCanvas(chordTones:chordTones(for:p),ghost:ghostNotes(for:p),scale:keyScale,pattern:p,projectID:session.project.id,revision:session.project.revision,clipID:clip?.id,sectionID:session.section.id,selected:selected,rows:rows,barWidth:barWidth,snap:snap,paste:pasteLanding(p),editingChanged:{noteDragging=$0},select:{id in selected=id},insert:{tick,pitch in add(p,tick:tick,pitch:pitch)},move:{id,tick,pitch in change(p.id){NoteEditing.move(id,in:&$0,tick:tick,pitch:pitch,step:snap)}},resize:{id,duration in change(p.id){NoteEditing.resize(id,in:&$0,duration:duration,step:snap)}},hold:{pitch in if let pitch,let id=track?.id{session.previewHold(pitches:[pitch],trackID:id)}else{session.endHold()}},bpm:session.project.bpm,draw:{tick,pitch,duration in addDrawn(p,tick:tick,pitch:pitch,duration:duration)})
                            .frame(width:CGFloat(p.length)/CGFloat(barTicks)*barWidth,height:CGFloat(rows.height))
                            .overlay(alignment:.topLeading){if let clip{RollPlayhead(audio:session.audio,clip:clip,length:p.length,barWidth:barWidth)}}
                    }
                }
                // 66 · J: the roll is a dense editor; past AX2 keys and bars show in the large content viewer.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .background(Color.panel)
            Text("Tap to add · hold and drag to move · drag selected note end to resize").font(.caption2).foregroundStyle(Color.muted).padding(.horizontal,16).padding(.top,7)
        }.frame(maxHeight:.infinity)
    }
    func eventList(_ p:Pattern)->some View {
        List {
            ForEach((p.notes ?? []).sorted{$0.tick<$1.tick}){n in
                Button{selected=n.id;preview(n.pitch)}label:{
                    if dynamicType.isAccessibilitySize {
                        VStack(alignment:.leading,spacing:8){
                            HStack(alignment:.firstTextBaseline){Text(noteName(n.pitch)).foregroundStyle(Color.mint);Spacer(minLength:8);if selected==n.id{Image(systemName:"checkmark")}}
                            noteDetails(n).fixedSize(horizontal:false,vertical:true)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }else{
                        HStack{Text(noteName(n.pitch)).foregroundStyle(Color.mint);Spacer();noteDetails(n);if selected==n.id{Image(systemName:"checkmark")}}
                    }
                }.accessibilityIdentifier("notes.row.\(n.id)").listRowBackground(Color.panel)
            }
        }.scrollContentBackground(.hidden).accessibilityIdentifier("notes.list")
    }
    private func noteDetails(_ note:NoteEvent)->some View {
        Text("\(note.tick/ppq+1):\(note.tick%ppq) · \(note.duration) ticks · v\(note.velocity)").font(.caption.monospaced())
    }
    /// The selected note and its resize grip in viewport content coordinates (key column 48, ruler 24).
    private var focusRect:(id:UUID,rect:CGRect)? {
        let rows=self.rows(pattern)
        guard let note,let top=rows.y(of:note.pitch) else{return nil}
        let x=48+CGFloat(note.tick)/CGFloat(barTicks)*barWidth,width=max(4,CGFloat(note.duration)/CGFloat(barTicks)*barWidth)+44
        return (note.id,CGRect(x:x,y:24+CGFloat(top+rows.rowHeight/2)-22,width:width,height:44))
    }
    func editBar(_ p:Pattern)->some View {
        HStack(spacing:2){
            // 66 · J: every edit of the selected note is a button (move, transpose, octave, duplicate, delete),
            // so no gesture is the only way; they scroll after the four note buttons.
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:2){
                    IconButton(symbol:"plus",label:"Add note",color:.mint){add(p,tick:(note.map{$0.tick+$0.duration} ?? 0),pitch:note?.pitch ?? 72)}.accessibilityIdentifier("notes.add")
                    IconButton(symbol:"doc.on.doc",label:"Copy note"){clipboard=note}.disabled(note==nil)
                    IconButton(symbol:"doc.on.clipboard",label:"Paste note"){paste(p)}.disabled(clipboard==nil)
                        .accessibilityValue(Text(verbatim:pasteLanding(p).map{landingWords($0)} ?? ""))
                    IconButton(symbol:"plus.square.on.square",label:"Duplicate note"){operate(.duplicate,in:p)}.disabled(note==nil)
                    IconButton(symbol:"trash",label:"Delete note",color:.record){operate(.delete,in:p)}.disabled(note==nil)
                    Rectangle().fill(Color.outline).frame(width:0.5,height:24).padding(.horizontal,4).accessibilityHidden(true)
                    ForEach([NoteOperation.earlier,.later,.down,.up,.octaveDown,.octaveUp]){operation in
                        Button{operate(operation,in:p)}label:{Image(systemName:operation.symbol).font(StudioTypography.icon).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                            .buttonStyle(StudioQuietButtonStyle(radius:22)).disabled(note==nil)
                            .accessibilityLabel(Text(verbatim:operation.title(fold:fold)))
                            .accessibilityShowsLargeContentViewer{Label(operation.title(fold:fold),systemImage:operation.symbol)}
                            .accessibilityIdentifier("notes.op.\(operation.rawValue)")
                    }
                }
            }.scrollBounceBehavior(.basedOnSize,axes:.horizontal)
                // 84: the row fades out before the Sound button. It used to stop dead against it, half an arrow showing.
                .mask{HStack(spacing:0){Color.black;LinearGradient(colors:[.black,.clear],startPoint:.leading,endPoint:.trailing).frame(width:14)}}
            if !dynamicType.isAccessibilitySize,let track {TrackSoundButton(session:session,trackID:track.id,compact:true).frame(width:80)}
            let count = Text("\(p.notes?.count ?? 0)").font(.caption.monospaced())
                .foregroundStyle(Color.muted).accessibilityIdentifier("notes.count")
            if Self.measureZoom {
                count.accessibilityValue(Text(verbatim: "\(renderedWidth),\(rollViewport.minY)"))
            } else { count }
        }
    }
    /// 66 · J: where Paste would put the copied note (drawn as a dashed outline before pasting).
    private func pasteLanding(_ p:Pattern)->NoteEvent?{clipboard.map{NotePaste.landing($0,after:note,patternLength:p.length,step:snap)}}
    /// "C5 at 2:1".
    private func landingWords(_ n:NoteEvent)->String{AccessCopy.format("%@ at %@",noteName(n.pitch),MusicalPosition(tick:n.tick).description)}
    private func paste(_ p:Pattern){
        guard let copied=clipboard else{return}
        let after=note
        var pasted:UUID?
        change(p.id){pasted=try NotePaste.paste(copied,after:after,into:&$0,step:snap)}
        if let pasted{selected=pasted;if let n=session.project.patterns.first(where:{$0.id==p.id})?.notes?.first(where:{$0.id==pasted}){AccessAnnouncer.say(landingWords(n))}}
    }
    /// One button's edit of the selected note, then the selection that follows (the copy, or none).
    private func operate(_ operation:NoteOperation,in p:Pattern){
        guard let id=selected else{return}
        var next:Set<UUID>=[]
        let keyRoot=session.project.keyRoot,minor=session.project.minor,fold=self.fold,snap=self.snap
        change(p.id){next=operation.apply(to:&$0,ids:[id],step:snap,fold:fold,keyRoot:keyRoot,minor:minor)}
        selected=next.first
        Luz.Haptics.selection()
        if let id=next.first,let n=session.project.patterns.first(where:{$0.id==p.id})?.notes?.first(where:{$0.id==id}){
            if operation == .down || operation == .up || operation == .octaveDown || operation == .octaveUp{preview(n.pitch)}
            AccessAnnouncer.say(landingWords(n))
        }
    }
    func change(_ id:UUID,_ action:(inout Pattern)throws->Void){session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==id}){try action(&p.patterns[i])}}}
    func add(_ p:Pattern,tick:Int,pitch:Int){Luz.Haptics.selection();change(p.id){try NoteEditing.insert(NoteEvent(tick:tick,duration:snap*2,pitch:pitch),into:&$0,step:snap)};selected=session.project.patterns.first{$0.id==p.id}?.notes?.last?.id;preview(pitch)}
    /// 66 · A note Apple Pencil drew (`PencilNoteDrawing`): one edit, selected and heard, as a tap's note.
    func addDrawn(_ p:Pattern,tick:Int,pitch:Int,duration:Int){Luz.Haptics.selection();change(p.id){try NoteEditing.insert(NoteEvent(tick:tick,duration:duration,pitch:pitch),into:&$0,step:snap)};selected=session.project.patterns.first{$0.id==p.id}?.notes?.last?.id;preview(pitch)}
    func preview(_ pitch:Int){if session.ensureAudio(),let id=track?.id,let i=session.project.tracks.firstIndex(where:{$0.id==id}){session.audio.previewNote(pitch,track:i)}}
    func isBlack(_ pitch:Int)->Bool{[1,3,6,8,10].contains(pitch%12)}
}

/// Pan belongs to the scroll view, while a pinch changes only musical time. The
/// UIKit viewport owns its offset, so changing the hosted SwiftUI ruler width
/// cannot reset the pitch rows or feed a second scroll-position transaction back.
private struct PianoRollViewport<Content: View>: UIViewControllerRepresentable {
    let bars: CGFloat
    @Binding var barWidth: CGFloat
    /// 66 · J: the rows' height (576 pt for two octaves of keys; folded rows may be fewer).
    var contentHeight: CGFloat = 576
    let editing: Bool
    /// The selected note (content coordinates) is scrolled into view when the selection changes.
    var focus: (id: UUID, rect: CGRect)? = nil
    let measure: ((CGFloat, CGRect) -> Void)?
    /// F9: the first bar (mostly) in view, reported only when it changes.
    var visibleBar: ((Int) -> Void)? = nil
    @ViewBuilder let content: () -> Content

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content())
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.update(content: content(), bars: bars, width: barWidth, height: contentHeight, editing: editing,
                          setWidth: { barWidth = $0 }, measure: measure)
        controller.visibleBar = visibleBar
        controller.reveal(focus)
    }

    final class Controller: UIViewController, UIScrollViewDelegate {
        private let scroll = UIScrollView()
        private let host: UIHostingController<Content>
        private var width: CGFloat = 240
        private var bars: CGFloat = 1
        private var rowsHeight: CGFloat = 576
        private var setWidth: ((CGFloat) -> Void)?
        private var measure: ((CGFloat, CGRect) -> Void)?
        private var lastMeasurement = CGRect.null
        private var lastContentWidth: CGFloat = 0
        var visibleBar: ((Int) -> Void)? { didSet { if oldValue == nil { reportVisibleBar() } } }
        private var lastVisibleBar = -1
        private var anchor: (width: CGFloat, viewX: CGFloat, contentX: CGFloat, y: CGFloat)?

        init(content: Content) {
            host = UIHostingController(rootView: content)
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            view = scroll
            scroll.accessibilityIdentifier = "notes.viewport"
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.panGestureRecognizer.maximumNumberOfTouches = 1
            // 66: fingers (and the pointer) scroll; Apple Pencil draws and moves notes (`PianoCanvasInput`).
            scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                                             NSNumber(value: UITouch.TouchType.indirect.rawValue),
                                                             NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            scroll.delegate = self
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify(_:)))
            scroll.addGestureRecognizer(pinch)
            addChild(host)
            host.view.backgroundColor = .clear
            scroll.addSubview(host.view)
            host.didMove(toParent: self)
        }

        func update(content: Content, bars: CGFloat, width: CGFloat, height: CGFloat, editing: Bool,
                    setWidth: @escaping (CGFloat) -> Void, measure: ((CGFloat, CGRect) -> Void)?) {
            loadViewIfNeeded()
            self.measure = measure
            self.setWidth = setWidth
            self.bars = bars
            self.rowsHeight = height
            self.width = width
            host.rootView = content
            scroll.panGestureRecognizer.isEnabled = !editing
            layoutCanvas()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            layoutCanvas()
            applyReveal()
        }
        private func layoutCanvas() {
            let size = CGSize(width: 48+bars*width, height: 24+rowsHeight)
            if host.view.frame.size != size { host.view.frame = CGRect(origin: .zero, size: size) }
            if scroll.contentSize != size { scroll.contentSize = size }
            reportGeometry()
            reportVisibleBar()
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) { reportGeometry(); reportVisibleBar() }
        /// The roll starts after the 48 pt key column; a bar counts once half of it is in view.
        private func reportVisibleBar() {
            guard let visibleBar, width > 0, bars > 0 else { return }
            let x = max(0, scroll.contentOffset.x - 48) + width / 2
            let bar = min(max(0, Int(bars.rounded(.up)) - 1), max(0, Int(x / width)))
            guard bar != lastVisibleBar else { return }
            lastVisibleBar = bar
            // Never change SwiftUI state inside its own update pass.
            DispatchQueue.main.async { visibleBar(bar) }
        }
        private func reportGeometry() {
            guard let measure else { return }
            let visible = scroll.bounds, contentWidth = scroll.contentSize.width
            guard visible != lastMeasurement || contentWidth != lastContentWidth else { return }
            lastMeasurement = visible; lastContentWidth = contentWidth
            // Measurements are exposed to the on-device geometry regression only.
            DispatchQueue.main.async { measure(contentWidth, visible) }
        }
        private var revealedID: UUID?
        private var focus: (id: UUID, rect: CGRect)?
        private var revealPending = false
        /// A newly selected note must be visible: the inspector that appears with the
        /// selection shrinks the roll on the next layout pass, so the request stays
        /// pending for a moment and is re-checked on every layout until the user scrolls.
        func reveal(_ focus: (id: UUID, rect: CGRect)?) {
            self.focus = focus
            guard let focus else { revealedID = nil; revealPending = false; return }
            if focus.id != revealedID {
                revealedID = focus.id; revealPending = true
                let id = focus.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    if self?.revealedID == id { self?.revealPending = false }
                }
            }
            applyReveal()
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { revealPending = false }
        private func applyReveal() {
            guard revealPending, anchor == nil, let focus, scroll.bounds.height > 0 else { return }
            let visible = scroll.bounds.inset(by: UIEdgeInsets(top: 24, left: 48, bottom: 0, right: 0))
            guard !visible.contains(focus.rect) else { return }
            var offset = scroll.contentOffset
            if focus.rect.maxY > visible.maxY { offset.y += focus.rect.maxY - visible.maxY + 12 }
            if focus.rect.minY < visible.minY { offset.y -= visible.minY - focus.rect.minY + 12 }
            if focus.rect.maxX > visible.maxX { offset.x += focus.rect.maxX - visible.maxX + 12 }
            if focus.rect.minX < visible.minX { offset.x -= visible.minX - focus.rect.minX + 12 }
            let maxX = max(0, scroll.contentSize.width - scroll.bounds.width)
            let maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
            scroll.setContentOffset(CGPoint(x: min(maxX, max(0, offset.x)), y: min(maxY, max(0, offset.y))), animated: false)
        }
        @objc private func magnify(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .began {
                let contentX = gesture.location(in: scroll).x
                anchor = (width, contentX-scroll.contentOffset.x, contentX, scroll.contentOffset.y)
                if scroll.isDecelerating { scroll.setContentOffset(scroll.contentOffset, animated: false) }
            }
            if gesture.state == .began || gesture.state == .changed || gesture.state == .ended, let anchor {
                let next = min(640, max(112, anchor.width*gesture.scale))
                width = next
                layoutCanvas()
                let x = anchor.contentX <= 48 ? anchor.contentX : 48+(anchor.contentX-48)*next/anchor.width
                let maxX = max(0, scroll.contentSize.width-scroll.bounds.width)
                let maxY = max(0, scroll.contentSize.height-scroll.bounds.height)
                scroll.setContentOffset(CGPoint(x: min(maxX, max(0, x-anchor.viewX)), y: min(maxY,max(0,anchor.y))), animated: false)
                setWidth?(next)
            }
            if [.ended, .cancelled, .failed].contains(gesture.state) { anchor = nil }
        }
    }
}

/// Only a hold beginning on a note may claim the move recognizer. In
/// particular, the full-size drawing has no drag recognizer on empty canvas.
///
/// 66 · Apple Pencil (December 2026 guidelines report: "in the piano roll Apple Pencil draws notes and fingers
/// scroll"): a Pencil stroke on empty canvas draws a note as long as the stroke, a stroke that starts on a note moves
/// it at once (no hold), a Pencil tap adds or selects as a finger's does. The viewport's scroll takes fingers and the
/// pointer only, so a finger keeps scrolling while the Pencil draws. Hovering (Pencil or pointer) shows the note a
/// tap would add and never adds it. iOS 27's `GestureInputKinds` can replace the touch-type checks later.
private struct PianoCanvasInput: UIViewRepresentable {
    let hitNote: (CGPoint) -> NoteEvent?
    let tap: (CGPoint) -> Void
    let drag: (NoteEvent, CGSize) -> Void
    let end: (CGSize) -> Void
    let cancel: () -> Void
    /// The stroke in progress (start, current), nil when it ends.
    var sketch: ((CGPoint, CGPoint)?) -> Void = { _ in }
    /// A finished stroke on empty canvas (start, end).
    var drawn: (CGPoint, CGPoint) -> Void = { _, _ in }
    /// The hovering Pencil or pointer, nil when it leaves.
    var hover: (CGPoint?) -> Void = { _ in }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var input: PianoCanvasInput
        var note: NoteEvent?
        var start: CGPoint = .zero
        var pencilNote: NoteEvent?
        var pencilStart: CGPoint = .zero
        init(_ input: PianoCanvasInput) { self.input = input }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if recognizer is UIPanGestureRecognizer {
                pencilStart = touch.location(in: recognizer.view)
                pencilNote = input.hitNote(pencilStart)
                return true
            }
            guard recognizer is UILongPressGestureRecognizer else { return true }
            // The Pencil moves notes with its own stroke; the hold stays the finger's.
            guard touch.type != .pencil else { return false }
            start = touch.location(in: recognizer.view)
            note = input.hitNote(start)
            return note != nil
        }
        /// A finger scrolling the roll while the Pencil draws: two touches, two recognizers, both at once.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            recognizer is UIPanGestureRecognizer && other.view is UIScrollView
        }
        @objc func penciled(_ recognizer: UIPanGestureRecognizer) {
            let location = recognizer.location(in: recognizer.view)
            if let pencilNote {
                let delta = CGSize(width: location.x-pencilStart.x, height: location.y-pencilStart.y)
                switch recognizer.state {
                case .began, .changed: input.drag(pencilNote, delta)
                case .ended: input.end(delta); self.pencilNote = nil
                case .cancelled, .failed: input.cancel(); self.pencilNote = nil
                default: break
                }
                return
            }
            switch recognizer.state {
            case .began, .changed: input.sketch((pencilStart, location))
            case .ended: input.sketch(nil); input.drawn(pencilStart, location)
            case .cancelled, .failed: input.sketch(nil)
            default: break
            }
        }
        @objc func hovered(_ recognizer: UIHoverGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed: input.hover(recognizer.location(in: recognizer.view))
            default: input.hover(nil)
            }
        }
        @objc func tapped(_ recognizer: UITapGestureRecognizer) { input.tap(recognizer.location(in: recognizer.view)) }
        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            let location = recognizer.location(in: recognizer.view)
            let delta = CGSize(width: location.x-start.x, height: location.y-start.y)
            switch recognizer.state {
            case .began, .changed:
                if let note { input.drag(note, delta) }
            case .ended: input.end(delta); note = nil
            case .cancelled, .failed: input.cancel(); note = nil
            default: break
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let delegate = context.coordinator
        let hold = UILongPressGestureRecognizer(target: delegate, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.35; hold.delegate = delegate
        let tap = UITapGestureRecognizer(target: delegate, action: #selector(Coordinator.tapped(_:)))
        tap.require(toFail: hold)
        let pencil = UIPanGestureRecognizer(target: delegate, action: #selector(Coordinator.penciled(_:)))
        pencil.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencil.maximumNumberOfTouches = 1
        pencil.delegate = delegate
        let hover = UIHoverGestureRecognizer(target: delegate, action: #selector(Coordinator.hovered(_:)))
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pencil)
        view.addGestureRecognizer(hover)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.input = self }
}

/// A chord under the pattern (pattern ticks): its root and every chord tone, as pitch classes.
struct ChordSpan:Equatable {let range:Range<Int>;let root:Int;let tones:Set<Int>}


/// Reference-type memo: reading or filling it never invalidates the view.
final class RollOverlayCache {
    struct Key: Equatable { let projectID: UUID; let revision: Int; let pattern: UUID; let clip: UUID?; let track: UUID?; let ghost: Bool }
    struct NowKey: Equatable { let chord: Chord; let keyRoot: Int; let minor: Bool; let spelling: String }
    private var ghostKey: Key?, ghostValue: [NoteEvent] = []
    private var tonesKey: Key?, tonesValue: [ChordSpan] = []
    private var timelineProject: UUID?
    private var timelineRevision = -1
    private var timelineValue: [ChordTones.Span] = []
    private var nowKey: NowKey?
    private var nowValue = ""
    /// F9: the song's chords, rebuilt only when the project or its revision changes.
    func timeline(projectID: UUID, revision: Int, compute: () -> [ChordTones.Span]) -> [ChordTones.Span] {
        if timelineProject != projectID || timelineRevision != revision {
            timelineValue = compute(); timelineProject = projectID; timelineRevision = revision
        }
        return timelineValue
    }
    /// F9: the "Now" text is spelled again only when the chord (or the key or spelling) changes.
    func summary(key: NowKey, compute: () -> String) -> String {
        if nowKey != key { nowValue = compute(); nowKey = key }
        return nowValue
    }
    func ghost(key: Key, compute: () -> [NoteEvent]) -> [NoteEvent] {
        if ghostKey != key { ghostValue = compute(); ghostKey = key }
        return ghostValue
    }
    func tones(key: Key, compute: () -> [ChordSpan]) -> [ChordSpan] {
        if tonesKey != key { tonesValue = compute(); tonesKey = key }
        return tonesValue
    }
}

/// 66 · Apple Pencil's stroke in progress and the hover preview. Observable on its own, so a moving Pencil redraws
/// only `RollPencilPreview`, never the canvas.
@MainActor @Observable final class RollPencil {
    var sketch:PencilNoteDrawing.Note?
    var hover:PencilNoteDrawing.Note?
}

/// The stroke's note (mint, filled) and the hovered tap's note (an outline only: hover never acts), placed on the
/// roll's rows like the notes (`RollCanvas.rect`).
private struct RollPencilPreview:View {
    let pencil:RollPencil
    let rows:PianoRollRows
    let barWidth:CGFloat

    var body:some View {
        ZStack(alignment:.topLeading){
            if let note=pencil.sketch {
                RoundedRectangle(cornerRadius:3).fill(Color.mint.opacity(0.55)).overlay{RoundedRectangle(cornerRadius:3).strokeBorder(Color.mint,lineWidth:1.5)}
                    .frame(width:width(note),height:height).offset(x:x(note),y:y(note))
            } else if let note=pencil.hover {
                RoundedRectangle(cornerRadius:3).strokeBorder(Color.mint.opacity(0.8),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                    .frame(width:width(note),height:height).offset(x:x(note),y:y(note))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func x(_ note:PencilNoteDrawing.Note)->CGFloat {CGFloat(note.tick)/CGFloat(barTicks)*barWidth}
    private func y(_ note:PencilNoteDrawing.Note)->CGFloat {CGFloat(rows.y(of:note.pitch) ?? -rows.rowHeight)+2}
    private var height:CGFloat {max(4,CGFloat(rows.rowHeight)-4)}
    private func width(_ note:PencilNoteDrawing.Note)->CGFloat {max(4,CGFloat(note.duration)/CGFloat(barTicks)*barWidth-2)}
}

/// 84 · The line where the song plays, over the roll. It reads the engine itself: the notes, the tools and their menus are not drawn anew
/// thirty times a second.
private struct RollPlayhead:View {
    let audio:AudioController
    let clip:Clip
    let length:Int
    let barWidth:CGFloat
    /// The tick of the pattern that sounds, nil outside the clip.
    private var tick:Double? {
        let position=audio.tick-Double(clip.start)
        guard length>0,position>=0,position<Double(clip.length) else{return nil}
        return (position+Double(clip.offset)).truncatingRemainder(dividingBy:Double(length))
    }
    var body:some View {
        if let tick{
            Rectangle().fill(Color.mint).frame(width:1.5).frame(maxHeight:.infinity)
                .offset(x:CGFloat(tick)/CGFloat(barTicks)*barWidth-0.75)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// F9 · "Now: Dm (D F A)": the chord at the playhead while the song plays, else at `restingTick`; nothing where no chord sounds.
private struct RollChordNow:View {
    let audio:AudioController
    let restingTick:Int
    let timeline:[ChordTones.Span]
    let keyRoot:Int
    let minor:Bool
    let spelling:PitchSpelling
    let spellingValue:String
    let overlays:RollOverlayCache
    private var summary:String? {
        let tick=audio.playing && audio.tick.isFinite ? max(0,Int(audio.tick)):restingTick
        guard let span=ChordTones.span(at:tick,in:timeline) else{return nil}
        return overlays.summary(key:.init(chord:span.chord,keyRoot:keyRoot,minor:minor,spelling:spellingValue)){
            ChordTones.summary(span.chord,keyRoot:keyRoot,minor:minor,spelling:spelling)
        }
    }
    var body:some View {
        if let summary{
            Text(String(format:NSLocalizedString("Now: %@",comment:"Piano roll: the chord at the playhead and its notes"),summary))
                .font(.caption2.weight(.semibold)).foregroundStyle(Color.harmony)
                .lineLimit(1).truncationMode(.tail)
                .accessibilityIdentifier("notes.chord-now")
        }
    }
}

private struct RollCanvas:View {
    var chordTones:[ChordSpan]=[]
    var ghost:[NoteEvent]=[]
    /// F9: pitch classes of the song key's scale (faint row tint everywhere).
    var scale:Set<Int>=[]
    let pattern:Pattern;let projectID:UUID;let revision:Int;let clipID:UUID?;let sectionID:UUID
    let selected:UUID?;let rows:PianoRollRows;let barWidth:CGFloat;let snap:Int
    /// 66 · J: where Paste would put the copied note, outlined with dashes (nil = nothing copied).
    var paste:NoteEvent?=nil
    let editingChanged:(Bool)->Void
    let select:(UUID?)->Void;let insert:(Int,Int)->Void;let move:(UUID,Int,Int)->Void;let resize:(UUID,Int)->Void
    /// U29: the pitch a held note sounds at while it is moved (nil when the finger lifts).
    var hold:(Int?)->Void={_ in}
    /// 59: the song tempo, for drawing a note's vibrato in time.
    var bpm:Double=120
    /// 66: a note Apple Pencil drew (tick, pitch, duration).
    var draw:(Int,Int,Int)->Void={_,_,_ in}
    @Environment(\.scenePhase) private var scenePhase
    /// 66: the Pencil's stroke and the hover preview, kept outside the canvas's state so only their outline redraws.
    @State private var pencil=RollPencil()
    @State private var interaction:Interaction?
    @State private var gestureAnchor:Anchor?
    @State private var invalidated=false
    @GestureState private var resizing=false
    @Namespace private var canvasSpace

    private enum Operation:Equatable {case move,resize}
    private struct Context:Equatable {
        let projectID:UUID;let revision:Int;let clipID:UUID?;let sectionID:UUID;let patternID:UUID
        let length:Int;let selected:UUID?;let rows:PianoRollRows;let barWidth:CGFloat;let snap:Int
    }
    private struct Anchor {
        let context:Context;let operation:Operation;let original:NoteEvent
    }
    private struct Interaction {
        let anchor:Anchor
        var preview:NoteEvent
        var original:NoteEvent {anchor.original}
    }
    private var context:Context {Context(projectID:projectID,revision:revision,clipID:clipID,sectionID:sectionID,patternID:pattern.id,length:pattern.length,selected:selected,rows:rows,barWidth:barWidth,snap:snap)}
    private var selectedNote:NoteEvent? {pattern.notes?.first{$0.id==selected}}
    private var displayedSelection:NoteEvent? {interaction?.preview ?? selectedNote}
    private var contentWidth:CGFloat {CGFloat(pattern.length)/CGFloat(barTicks)*barWidth}
    private var touching:Bool {gestureAnchor != nil || resizing}
    private var rowHeight:CGFloat {CGFloat(rows.rowHeight)}
    private var rowsHeight:CGFloat {CGFloat(rows.height)}
    private func rect(_ n:NoteEvent)->CGRect {CGRect(x:CGFloat(n.tick)/CGFloat(barTicks)*barWidth,y:CGFloat(rows.y(of:n.pitch) ?? -rows.rowHeight)+2,width:max(4,CGFloat(n.duration)/CGFloat(barTicks)*barWidth-2),height:rowHeight-4)}
    private func hit(_ point:CGPoint)->NoteEvent? {(pattern.notes ?? []).filter{rows.contains($0.pitch)}.sorted{($0.id==selected ? 0:1)<($1.id==selected ? 0:1)}.first{rect($0).insetBy(dx:-8,dy:-2).contains(point)}}
    private func endpoint(_ note:NoteEvent)->CGFloat {CGFloat(note.tick+note.duration)/CGFloat(barTicks)*barWidth}
    private func gripCenter(_ note:NoteEvent)->CGPoint {CGPoint(x:min(max(22,endpoint(note)+14),max(22,contentWidth-22)),y:min(rowsHeight-22,max(22,rect(note).midY)))}
    private func position(_ tick:Int)->String {MusicalPosition(tick:tick).description}
    /// 66: the note a Pencil stroke from `start` to `end` draws (the shared model rule, `PencilNoteDrawing`), on the
    /// rows shown (J's folds: a stroke lands on a shown row, as a tap does).
    private func pencilNote(from start:CGPoint,to end:CGPoint)->PencilNoteDrawing.Note? {
        PencilNoteDrawing.stroke(startX:Double(start.x),startY:Double(start.y),endX:Double(end.x),barWidth:Double(barWidth),rows:rows,step:snap,patternLength:pattern.length)
    }

    var body:some View {
        ZStack(alignment:.topLeading){
            drawing.allowsHitTesting(false)
            PianoCanvasInput(hitNote: hit, tap: { point in
                if let note = hit(point) { select(note.id) }
                else { insert(Int(point.x/barWidth*CGFloat(barTicks)), rows.pitch(atY:Double(point.y))) }
            }, drag: { note, translation in
                update(.move, translation: translation, note: note)
            }, end: { translation in
                finish(.move, translation: translation)
            }, cancel: cancel, sketch: { stroke in
                pencil.sketch = stroke.flatMap { stroke in pencilNote(from: stroke.0, to: stroke.1) }
            }, drawn: { start, end in
                if let note = pencilNote(from: start, to: end) { draw(note.tick, note.pitch, note.duration) }
            }, hover: { point in
                pencil.hover = point.flatMap { point in hit(point) == nil ? PencilNoteDrawing.tap(x: Double(point.x), y: Double(point.y), barWidth: Double(barWidth), rows: rows, step: snap, patternLength: pattern.length) : nil }
            })
            .accessibilityLabel("Piano roll")
            .accessibilityValue(Text(verbatim:selectedNote.map{MusicalNotation.noteName($0.pitch,keyRoot:0,minor:false)+" · "+MusicalPosition(tick:$0.tick).description+expressionWords($0)} ?? NSLocalizedString("No note selected",comment:"Piano roll")))
            .accessibilityHint("Swipe up or down to move between notes. The Actions rotor moves the selected note.")
            // I91: VoiceOver walks notes in time order and moves the selected one.
            .accessibilityAdjustableAction{direction in
                let ordered=(pattern.notes ?? []).sorted{($0.tick,$0.pitch)<($1.tick,$1.pitch)}
                guard !ordered.isEmpty else{return}
                let index=ordered.firstIndex{$0.id==selected}
                switch direction{
                case .increment:select(ordered[index.map{min(ordered.count-1,$0+1)} ?? 0].id)
                case .decrement:select(ordered[index.map{max(0,$0-1)} ?? ordered.count-1].id)
                @unknown default:break
                }
            }
            .accessibilityAction(named:Text("Move later by a step")){if let note=selectedNote{move(note.id,note.tick+snap,note.pitch)}}
            .accessibilityAction(named:Text("Move earlier by a step")){if let note=selectedNote{move(note.id,max(0,note.tick-snap),note.pitch)}}
            .accessibilityAction(named:Text("Up a semitone")){if let note=selectedNote{move(note.id,note.tick,min(127,note.pitch+1))}}
            .accessibilityAction(named:Text("Down a semitone")){if let note=selectedNote{move(note.id,note.tick,max(0,note.pitch-1))}}
            .accessibilityIdentifier("notes.canvas")
            RollPencilPreview(pencil:pencil,rows:rows,barWidth:barWidth)
            if let note=displayedSelection,rows.contains(note.pitch) {
                resizeGrip(note).position(gripCenter(note))
            }
            if let draft=interaction?.preview {
                endpointGuide(draft)
                readout(draft).allowsHitTesting(false)
            }
        }
        .coordinateSpace(name:canvasSpace)
        .onChange(of:context){_,_ in
            if touching || gestureAnchor != nil{interaction=nil;gestureAnchor=nil;invalidated=touching;editingChanged(false)}
        }
        .onChange(of:resizing){_,active in
            // Resetting GestureState can precede onEnded. Remove the visible
            // draft and release scrolling, but keep the immutable start anchor
            // for completion. A system cancellation never invokes onEnded.
            // update() takes ownership only when the touch actually found a note.
            // Holding blank canvas must still allow a one-finger pan.
            if !active { interaction=nil; invalidated=false; editingChanged(false) }
        }
        .onChange(of:scenePhase){_,phase in if phase != .active{interaction=nil;gestureAnchor=nil;invalidated=touching;editingChanged(false)}}
        .onDisappear{cancel()}
    }
    private var drawing:some View {
        Canvas{context,size in
            for (row,pitch) in rows.pitches.enumerated() {
                let y=CGFloat(row)*rowHeight
                let black=[1,3,6,8,10].contains(pitch%12)
                context.fill(Path(CGRect(x:0,y:y,width:size.width,height:rowHeight)),with:.color(black ? .ink:.panel))
                var line=Path();line.move(to:CGPoint(x:0,y:y));line.addLine(to:CGPoint(x:size.width,y:y))
                context.stroke(line,with:.color(pitch%12==11 ? .outline:.raised),lineWidth:0.5)
            }
            drawChordRows(in:context,width:size.width)
            for step in 0...pattern.length/snap {
                let position=step*snap,x=CGFloat(position)/CGFloat(barTicks)*barWidth
                let bar=position%barTicks==0,beat=position%ppq==0
                var line=Path();line.move(to:CGPoint(x:x,y:0));line.addLine(to:CGPoint(x:x,y:size.height))
                let color:Color=bar ? .muted.opacity(0.5):beat ? .outline:.raised
                context.stroke(line,with:.color(color),lineWidth:bar ? 1:0.5)
            }
            for note in ghost where rows.contains(note.pitch) {
                context.fill(Path(roundedRect:rect(note),cornerRadius:3),with:.color(.studioText.opacity(0.12)))
            }
            let drag=interaction
            for original in pattern.notes ?? [] {
                var note=original
                if let drag,drag.original.id==original.id{note=drag.preview}
                guard rows.contains(note.pitch) else{continue}
                let r=rect(note),active=note.id==selected || note.id==drag?.original.id
                let shape=Path(roundedRect:r,cornerRadius:4)
                context.fill(shape,with:.color(.mint.opacity(active ? 1:0.35+Double(note.velocity)/254)))
                context.stroke(shape,with:.color(active ? .studioText.opacity(0.8):.mint.opacity(0.45)),lineWidth:active ? 1:0.5)
                // The cap and endpoint belong to the note's actual rectangle;
                // neither introduces a second animated geometry while held.
                if r.width>6 {
                    let top=CGRect(x:r.minX+3,y:r.minY+2,width:r.width-6,height:1)
                    context.fill(Path(top),with:.color(active ? .studioText.opacity(0.6):.mint.opacity(0.4)))
                    if active{context.fill(Path(CGRect(x:r.maxX-3,y:r.minY+4,width:2,height:12)),with:.color(.ink))}
                }
                if note.id==drag?.original.id {
                    context.stroke(Path(roundedRect:rect(original),cornerRadius:4),with:.color(.mint.opacity(0.35)),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                }
                // 59: a sung bend and vibrato drawn over the note as a 1 pt ivory line.
                if let expression=note.expression,!expression.isEmpty {
                    context.stroke(expressionPath(note,expression:expression,in:r),with:.color(.studioText.opacity(0.9)),lineWidth:1)
                }
                // I29: a note outside the chord sounding under it gets a harmony-coloured mark.
                if let span=chordTones.first(where:{$0.range.contains(note.tick)}),!span.tones.contains(note.pitch%12) {
                    context.fill(Path(ellipseIn:CGRect(x:r.minX+2,y:r.midY-3,width:6,height:6)),with:.color(.harmony))
                }
            }
            // 66 · J: the paste preview, where the copied note lands.
            if let paste,rows.contains(paste.pitch){
                context.stroke(Path(roundedRect:rect(paste),cornerRadius:4),with:.color(.studioText.opacity(0.8)),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
            }
        }
    }
    /// 59 · A note's pitch curve: bends and vibrato in cents around its row (24 pt a semitone),
    /// sampled every 3 pt across the note.
    private func expressionPath(_ note:NoteEvent,expression:NoteExpression,in r:CGRect)->Path {
        var path=Path()
        let ticksPerSecond=max(1,bpm)/60*Double(ppq)
        let step:CGFloat=3
        var x=r.minX
        while x<=r.maxX {
            let tick=Double(x-r.minX)/Double(barWidth)*Double(barTicks)
            let cents=expression.curve(atSeconds:tick/ticksPerSecond,bpm:bpm)
            let y=min(r.midY+60,max(r.midY-60,r.midY-CGFloat(cents/100)*24))
            if x==r.minX{path.move(to:CGPoint(x:x,y:y))}else{path.addLine(to:CGPoint(x:x,y:y))}
            x+=step
        }
        return path
    }
    /// 59 · ", bend up, vibrato" for VoiceOver (empty without expression).
    private func expressionWords(_ note:NoteEvent)->String {
        let words=VoiceNotes.descriptionKeys(note).map{NSLocalizedString($0,comment:"Note expression")}
        return words.isEmpty ? "":", "+words.joined(separator:", ")
    }
    /// F9: rows to sketch a melody on. Scale tones of the song key get a faint tint
    /// everywhere; inside each chord its tones are tinted, the root strongest.
    /// One rectangle per tinted row and chord, behind the grid lines and notes.
    private func drawChordRows(in context:GraphicsContext,width:CGFloat){
        for (row,pitch) in rows.pitches.enumerated() where scale.contains(pitch%12) {
            context.fill(Path(CGRect(x:0,y:CGFloat(row)*rowHeight,width:width,height:rowHeight)),with:.color(.harmony.opacity(0.06)))
        }
        for span in chordTones {
            let minX=CGFloat(span.range.lowerBound)/CGFloat(barTicks)*barWidth
            let maxX=min(width,CGFloat(span.range.upperBound)/CGFloat(barTicks)*barWidth)
            guard maxX>minX else{continue}
            for (row,pitch) in rows.pitches.enumerated() {
                let opacity=chordRowOpacity(pitch%12,in:span)
                guard opacity>0 else{continue}
                context.fill(Path(CGRect(x:minX,y:CGFloat(row)*rowHeight,width:maxX-minX,height:rowHeight)),with:.color(.harmony.opacity(opacity)))
            }
        }
    }
    private func chordRowOpacity(_ pitchClass:Int,in span:ChordSpan)->Double{
        if pitchClass==span.root{return 0.30}
        return span.tones.contains(pitchClass) ? 0.18:0
    }
    private func resizeGrip(_ note:NoteEvent)->some View {
        Image(systemName:"arrow.left.and.right").font(.system(.caption, weight: .bold)).foregroundStyle(Color.ink)
            .frame(width:28,height:28).background(Color.mint,in:Circle())
            .overlay{Circle().stroke(Color.studioText.opacity(0.7),lineWidth:1).frame(width:28,height:28)}
            .frame(width:44,height:44).contentShape(Rectangle())
            .accessibilityLabel("Resize note").accessibilityValue("\(note.duration) ticks")
            .accessibilityAddTraits(.isButton).accessibilityIdentifier("notes.resize-handle")
            .accessibilityAdjustableAction{direction in
                guard interaction==nil else{return}
                switch direction{case .increment:resize(note.id,note.duration+snap);case .decrement:resize(note.id,note.duration-snap);@unknown default:break}
            }
            .highPriorityGesture(DragGesture(minimumDistance:0,coordinateSpace:.named(canvasSpace))
                .updating($resizing){_,active,_ in active=true}
                .onChanged{drag in update(.resize,translation:drag.translation,note:selectedNote)}
                .onEnded{drag in finish(.resize,translation:drag.translation)})
    }
    private func endpointGuide(_ note:NoteEvent)->some View {
        Path{path in path.move(to:CGPoint(x:endpoint(note),y:max(0,rect(note).minY-58)));path.addLine(to:CGPoint(x:endpoint(note),y:min(rowsHeight,rect(note).maxY+10)))}
            .stroke(Color.mint,style:StrokeStyle(lineWidth:1,dash:[3,3])).allowsHitTesting(false)
    }
    private func readout(_ note:NoteEvent)->some View {
        VStack(spacing:3){
            Text("End \(position(note.tick+note.duration))").font(.system(.caption,design:.monospaced,weight:.semibold))
            Text("\(Double(note.duration)/Double(ppq),specifier:"%.2f") beats").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
        }.foregroundStyle(Color.studioText).padding(.horizontal,12).padding(.vertical,8)
            .background(Color.raised,in:RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
            .overlay{RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).stroke(Color.mint,lineWidth:1)}
            .fixedSize().position(readoutPosition(note))
            .accessibilityIdentifier("notes.drag-preview")
    }
    /// Above the finger when there is room, otherwise beside it: never under it.
    private func readoutPosition(_ note:NoteEvent)->CGPoint {
        let finger=gripCenter(note)
        let center=NoteGesturePreview.readoutCenter(finger:.init(x:Double(finger.x),y:Double(finger.y)),noteMinY:Double(rect(note).minY),
                                                    readoutWidth:128,readoutHeight:48,contentWidth:Double(contentWidth),contentHeight:rows.height)
        return CGPoint(x:center.x,y:center.y)
    }
    private func update(_ operation:Operation,translation:CGSize,note:NoteEvent?){
        guard !invalidated,let note else{return}
        if interaction==nil {
            let anchor=Anchor(context:context,operation:operation,original:note)
            gestureAnchor=anchor;interaction=Interaction(anchor:anchor,preview:note)
            editingChanged(true)
            if operation == .move{hold(note.pitch)}
        }
        guard let current=gestureAnchor,current.context==context,current.operation==operation,
              pattern.notes?.first(where:{$0.id==current.original.id})==current.original else{interaction=nil;gestureAnchor=nil;invalidated=true;editingChanged(false);return}
        let next=preview(current,translation:translation)
        // Luz: a tick each time the dragged note lands on a new step, pitch or length.
        if let old=interaction?.preview,old.tick != next.tick || old.pitch != next.pitch || old.duration != next.duration{Luz.Haptics.selection()}
        // U29: the held note follows the finger to its new pitch.
        if operation == .move,interaction?.preview.pitch != next.pitch{hold(next.pitch)}
        interaction?.preview=next
    }
    private func preview(_ interaction:Anchor,translation:CGSize)->NoteEvent {
        // Build 44: the same model function computes the drawn and the saved note.
        NoteGesturePreview.preview(interaction.original,operation:interaction.operation == .resize ? .resize:.move,
                                   patternLength:pattern.length,translationX:Double(translation.width),translationY:Double(translation.height),
                                   barWidth:Double(barWidth),step:snap,rows:rows)
    }
    private func finish(_ operation:Operation,translation:CGSize){
        defer{cancel()}
        guard !invalidated,let current=gestureAnchor,current.operation==operation,current.context==context,
              pattern.notes?.first(where:{$0.id==current.original.id})==current.original else{return}
        let final=preview(current,translation:translation)
        guard final != current.original else{return}
        select(final.id)
        switch operation{case .move:move(final.id,final.tick,final.pitch);case .resize:resize(final.id,final.duration)}
    }
    private func cancel(){interaction=nil;gestureAnchor=nil;invalidated=false;editingChanged(false);hold(nil)}
}

private struct NoteInspector:View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    private var layout:AnyLayout{dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:8)):AnyLayout(HStackLayout(spacing:16))}
    @Bindable var session:Session;let patternID:UUID;let note:NoteEvent;let snap:Int;let spelling:PitchSpelling
    private var noteName:String{MusicalNotation.noteName(note.pitch,keyRoot:session.project.keyRoot,minor:session.project.minor,spelling:spelling)}
    func edit(_ action:(inout NoteEvent)->Void){session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==patternID}),let j=p.patterns[i].notes?.firstIndex(where:{$0.id==note.id}){action(&p.patterns[i].notes![j])}}}
    var body:some View {
        VStack(spacing:6){
            layout{Stepper(noteName,value:Binding(get:{note.pitch},set:{v in edit{$0.pitch=v}}),in:0...127).accessibilityLabel("Note pitch").accessibilityValue(Text(verbatim:noteName)).accessibilityIdentifier("notes.selection.pitch");Text("\(note.duration) ticks").monospacedDigit().accessibilityIdentifier("notes.selection.duration")}
            layout{Stepper("Start",onIncrement:{move(note.tick+snap)},onDecrement:{move(note.tick-snap)}).accessibilityLabel("Note start").accessibilityValue(MusicalPosition(tick:note.tick).description).accessibilityIdentifier("notes.selection.start");Stepper("Length",onIncrement:{resize(note.duration+snap)},onDecrement:{resize(note.duration-snap)}).accessibilityLabel("Note duration")}
            HStack{Text("Velocity").font(.caption);Slider(value:Binding(get:{Double(note.velocity)},set:{v in session.coalescedMusicEdit{p in if let i=p.patterns.firstIndex(where:{$0.id==patternID}),let j=p.patterns[i].notes?.firstIndex(where:{$0.id==note.id}){p.patterns[i].notes?[j].velocity=Int(v)}}}),in:1...127,step:1,onEditingChanged:{_ in session.mixerGesture=false}).accessibilityLabel("Note velocity");Text("\(note.velocity)").font(.caption.monospaced()).frame(width:28)}
        }.padding(.horizontal,16).font(.caption).background(Color.panel)
            .overlay(alignment:.top){Rectangle().fill(Color.outline.opacity(0.6)).frame(height:0.5)}
            .overlay(alignment:.bottom){Rectangle().fill(Color.outline.opacity(0.6)).frame(height:0.5)}
    }
    func move(_ tick:Int){session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==patternID}){NoteEditing.move(note.id,in:&p.patterns[i],tick:tick,pitch:note.pitch,step:snap)}}}
    func resize(_ duration:Int){session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==patternID}){NoteEditing.resize(note.id,in:&p.patterns[i],duration:duration,step:snap)}}}
}

/// Waves 2–3 note tools: one undoable edit on the selected note or the whole pattern.
private struct NoteToolsMenu: View {
    @Bindable var session: Session
    @AppStorage("notes.ghost") private var showGhost = true
    let patternID: UUID
    let selected: UUID?
    var body: some View {
        Menu {
            // 57: a melody, ostinato or riff in the song's scale (A/B/C on this iPhone, finer with Claude).
            Button("Write in the scale…", systemImage: "music.quarternote.3") { session.openGenerator(.melodyWriter) }.accessibilityIdentifier("melody.open")
            Button("Melody ideas…", systemImage: "wand.and.stars") { session.toolPatternID = patternID; session.sheet = .melodyIdeas }
            // I7: simpler, busier or swung versions of this part.
            Button("Variations of this part…", systemImage: "dial.medium") { session.toolPatternID = patternID; session.sheet = .variations }
            Button("Lyrics…", systemImage: "text.quote") { session.sheet = .lyrics }
            // I28: a harmony line on a new track, a third or sixth away in the key.
            Menu("Second voice", systemImage: "music.note.list") {
                ForEach(Harmonizer.Interval.allCases, id: \.self) { interval in
                    Button(LocalizedStringKey(interval.title)) { session.addSecondVoice(patternID: patternID, interval: interval) }
                }
            }
            Button("Humanize timing and velocity") { apply { notes, ids, length in NoteTools.humanize(notes, ids: ids, timing: 18, velocity: 10, seed: UInt64(session.project.revision) &+ 1, length: length) } }
            Button("Legato") { apply { notes, ids, length in NoteTools.legato(notes, ids: ids, length: length) } }
            Button("Staccato") { apply { notes, ids, _ in NoteTools.staccato(notes, ids: ids) } }
            Button("Up one step in the key") { apply { notes, ids, _ in NoteTools.scaleTranspose(notes, ids: ids, steps: 1, root: session.project.keyRoot, minor: session.project.minor) } }
            Toggle("Show other parts", isOn: $showGhost)
            // 60 · Syllables under the notes and the part's words laid on them (design §6.2).
            SyllableTools(session: session, patternID: patternID)
            Button("Down one step in the key") { apply { notes, ids, _ in NoteTools.scaleTranspose(notes, ids: ids, steps: -1, root: session.project.keyRoot, minor: session.project.minor) } }
            // I21 · I22: group edits keep the shape of the phrase; velocity stays 1–127.
            Menu("Velocity") {
                Button("Soft (60)") { group { NoteSelection.setVelocity(&$0, ids: $1, to: 60) } }
                Button("Medium (90)") { group { NoteSelection.setVelocity(&$0, ids: $1, to: 90) } }
                Button("Loud (118)") { group { NoteSelection.setVelocity(&$0, ids: $1, to: 118) } }
                Button("Louder (+10)") { group { NoteSelection.offsetVelocity(&$0, ids: $1, by: 10) } }
                Button("Softer (−10)") { group { NoteSelection.offsetVelocity(&$0, ids: $1, by: -10) } }
                Button("Crescendo") { group { NoteSelection.ramp(&$0, ids: $1, from: 55, to: 115) } }
                Button("Diminuendo") { group { NoteSelection.ramp(&$0, ids: $1, from: 115, to: 55) } }
            }.accessibilityIdentifier("notes.tools.velocity")
            Menu("Timing") {
                Button("Twice as long") { group { NoteSelection.stretch(&$0, ids: $1, factor: 2) } }
                Button("Half as long") { group { NoteSelection.stretch(&$0, ids: $1, factor: 0.5) } }
                Button("Earlier by a 1/16") { group { NoteSelection.shift(&$0, ids: $1, ticks: -ppq / 4, semitones: 0) } }
                Button("Later by a 1/16") { group { NoteSelection.shift(&$0, ids: $1, ticks: ppq / 4, semitones: 0) } }
                Button("Up an octave") { group { NoteSelection.shift(&$0, ids: $1, ticks: 0, semitones: 12) } }
                Button("Down an octave") { group { NoteSelection.shift(&$0, ids: $1, ticks: 0, semitones: -12) } }
            }.accessibilityIdentifier("notes.tools.timing")
            // I28: the phrase of this section, fitted to another section's chords.
            if let index = session.project.tracks.firstIndex(where: { $0.id == session.noteTrackID && $0.role == .melody }) {
                Menu("Copy phrase to section") {
                    ForEach(session.project.sections.filter { $0.id != session.section.id }) { target in
                        Button(target.name) {
                            let source = session.section
                            session.edit { try PhraseCopy.copy(track: index, from: source, to: target, in: &$0) }
                        }
                    }
                }.accessibilityIdentifier("notes.tools.copy-phrase")
            }
        } label: {
            Label(selected == nil ? "Tools · all notes" : "Tools · selected note", systemImage: "wand.and.stars")
                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }.accessibilityIdentifier("notes.tools")
    }

    private func apply(_ transform: @escaping ([NoteEvent], Set<UUID>, Int) -> [NoteEvent]) {
        let id = patternID, target = selected
        session.edit { project in
            guard let index = project.patterns.firstIndex(where: { $0.id == id }) else { return }
            let notes = project.patterns[index].notes ?? []
            let ids: Set<UUID> = target.map { Set([$0]) } ?? Set(notes.map(\.id))
            project.patterns[index].notes = transform(notes, ids, project.patterns[index].length)
        }
    }

    private func group(_ change: @escaping (inout Pattern, Set<UUID>) -> Void) {
        let id = patternID, target = selected
        session.edit { project in
            guard let index = project.patterns.firstIndex(where: { $0.id == id }) else { return }
            let ids: Set<UUID> = target.map { Set([$0]) } ?? Set((project.patterns[index].notes ?? []).map(\.id))
            change(&project.patterns[index], ids)
        }
    }
}
