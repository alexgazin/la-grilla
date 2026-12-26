import SwiftUI
import UIKit
import MusicDomain
import Observation

/// Read-only native QA inputs. Keep the latest raw framework anchor outside
/// the drag log ring; no target or musical result is supplied to the gesture.
@MainActor @Observable private final class GridZoomDiagnostics {
    static let shared=GridZoomDiagnostics()
    static let enabled=ProcessInfo.processInfo.arguments.contains("--uitesting")
    private(set) var report=""
    @ObservationIgnored private var sequence=0
    @ObservationIgnored private var beginLine=""
    @ObservationIgnored private var requestLine=""
    @ObservationIgnored private var awaitingAck=false
    @ObservationIgnored private var request:Request?
    private struct Request {
        let magnification:Double
        let position:TimelineZoom.Position
        let frozenAnchorX:Double
        let frozenAnchorBars:Double
    }
    func begin(unitAnchorX:Double,viewportWidth:Double,offset:Double,contentWidth:Double,barWidth:Double){
        guard Self.enabled else{return}
        sequence+=1;request=nil;requestLine="";awaitingAck=false
        beginLine="BEGIN id=\(sequence) unitAnchorX=\(unitAnchorX) viewportWidth=\(viewportWidth) offset=\(offset) contentWidth=\(contentWidth) barWidth=\(barWidth)"
        report=beginLine
    }
    func observeRequest(magnification:Double,position:TimelineZoom.Position,reference:TimelineZoom){
        guard Self.enabled else{return}
        // Fixed-size numeric storage only; no per-frame published log/string.
        request=Request(magnification:magnification,position:position,frozenAnchorX:reference.anchorX,frozenAnchorBars:reference.anchorBars)
    }
    func finish(viewportWidth:Double,offset:Double,contentWidth:Double,barCount:Int){
        guard Self.enabled,let request else{return}
        requestLine="REQUEST id=\(sequence) magnification=\(request.magnification) width=\(request.position.barWidth) offset=\(request.position.offset) frozenAnchorX=\(request.frozenAnchorX) frozenAnchorBars=\(request.frozenAnchorBars)"
        awaitingAck=true;report=beginLine+"\n"+requestLine
        acknowledge(viewportWidth:viewportWidth,offset:offset,contentWidth:contentWidth,barCount:barCount)
    }
    func acknowledge(viewportWidth:Double,offset:Double,contentWidth:Double,barCount:Int){
        guard Self.enabled,awaitingAck,let request,
              abs(contentWidth-Double(barCount)*request.position.barWidth)<1,
              abs(offset-request.position.offset)<=0.5 else{return}
        awaitingAck=false
        report=beginLine+"\n"+requestLine+"\nACK id=\(sequence) viewportWidth=\(viewportWidth) offset=\(offset) contentWidth=\(contentWidth)"
    }
}
/// 58-LG: UI tests check behaviour, not motion, so the bottom panels' glass appears without morphing.
private struct GridGlassTransition:ViewModifier {
    @ViewBuilder func body(content:Content)->some View {
        if Luz.uiTesting{content.glassEffectTransition(.identity)}else{content}
    }
}
private struct GridZoomDiagnosticValue:ViewModifier {
    @ViewBuilder func body(content:Content)->some View {
        if GridZoomDiagnostics.enabled {
            // A leaf StaticText keeps its own AX value; the timeline container
            // can lose that value when hosting native clip controls.
            content.accessibilityIdentifier("grid.zoom-diagnostics")
                .accessibilityValue(Text(verbatim:GridZoomDiagnostics.shared.report))
        }else{content}
    }
}

/// 65 · The Grid's follow-scroll, outside observation: written every frame, read by no view's body.
@MainActor private final class GridFollow {
    var motion=PlayheadFollow()
    /// A finger is on the bars, or they still glide from one: the follow waits.
    var touching=false
    /// 66 · «К плейхеду»: shown once the playhead has been out of view for a moment.
    var catchPlayhead=CatchPlayhead()
}

struct ChordSelection: Identifiable {let id: UUID;let patternID: UUID;let tick: Int;let chord: Chord;var duration: Int = barTicks;var timelineTick: Int = 0}
struct GridView: View {
    @Bindable var session: Session
    @Environment(\.dynamicTypeSize) private var dynamicType
    @AppStorage("studio.pitchSpelling") private var pitchSpelling="automatic"
    @AppStorage("studio.showDegrees") private var showDegrees=false
    @State private var barWidth: CGFloat = 96
    /// U48: a double tap on a section chip renames it.
    @State private var renamingSection: UUID?
    /// The last chip tap: a second tap on the same section soon after is a double tap.
    @State private var lastChipTap: (id: UUID, time: Date)?
    /// U59: stronger contrast for the grid.
    @AppStorage("studio.gridContrast") private var gridContrast = false
    @State private var renameText = ""
    /// 66 · K: a TipKit moment tip shows above the grid (the gesture tips of U24 wait for it).
    @State private var momentTipShowing = false
    @State private var selection: ChordSelection?
    @State private var dragStart: Int?
    @State private var viewport=CGSize(width:440,height:630)
    @State private var zoomed=false
    @State private var timelinePosition=ScrollPosition(edge:.leading)
    @State private var timelineGeometry=TimelineGeometry()
    @State private var pinchReference:TimelineZoom?
    @State private var pendingZoom:TimelineZoom.Position?
    /// 65 · "Show the whole song": the bar width to come back to; nil when the overview is not on.
    @State private var detailBarWidth:CGFloat?
    /// 65 · A tap on the selected part lets go of the loop once a double tap (rename) is ruled out.
    @State private var pendingRelease:Task<Void,Never>?
    /// 65 · The follow-scroll (a reference: it changes every frame and no view draws from it).
    @State private var follow=GridFollow()
    /// 66 · Settings › Transport › Follow the playhead (on: the bars follow while the song plays).
    @AppStorage(TransportPreferences.followKey) private var followPlayhead=true
    /// 66 · «К плейхеду» shows, and which way the playhead is (set only when it changes, not every frame).
    @State private var catchShown=false
    @State private var catchAhead=true
    /// 66 · The loop a finger is drawing on the ruler (song bars from 0).
    @State private var loopDraft:Range<Int>?
    @GestureState private var pinchActive=false
    /// U29 · The chord under a holding finger: it sounds until the finger lifts.
    @GestureState private var heldChord:UUID?
    /// U29 · The release that ends a hold is not a tap that opens the chord editor.
    @State private var chordHoldEnded=false
    @State private var clipMode=ProcessInfo.processInfo.arguments.contains("--arrangement-clips")
    @State private var copyOnDrag=false
    @State private var clipSnap=barTicks
    @State private var clipSelection:ClipEditorSelection?
    @State private var pendingClipEditor:ClipEditorSelection?
    @State private var showClipList=false
    @State private var pendingClipInspector:ClipEditorSelection?
    @State private var targetTrack:UUID?
    @State private var resizeDraft:ClipResizeDraft?
    /// U31 · "Select": taps add clips (or a section's clips) to a batch for one action.
    @State private var selecting=false
    @State private var picked:Set<UUID>=[]
    /// 56 · Bars picked by tapping bar numbers (song bar indices, both ends included).
    @State private var barSelection:ClosedRange<Int>?
    /// 56 · One compilation per musical change for all lanes.
    @State private var compiled=GridCompiledNotes()
    /// 57 · Quick chord entry: the part and beat the next chord goes to.
    @State private var quickChord:QuickChordCursor?
    @AppStorage("chord.lastLength") private var quickBeats=4
    /// 58-LG: the two bottom panels morph in place (hint ↔ selection, tools ↔ chord entry).
    @Namespace private var gridGlass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct QuickChordCursor:Equatable{var sectionID:UUID;var beat:Int}
    private struct ClipResizeDraft {let payload:ArrangementDragPayload;let originalLength:Int;var length:Int;let start:Int}
    private struct TimelineGeometry:Equatable {
        var offset:CGFloat=0
        var viewportWidth:CGFloat=0
        var contentWidth:CGFloat=0
    }
    /// 61 · I: the layout class's metrics (`GridMetrics`); outside the iPad shell they are the iPhone's constants.
    @Environment(\.tablet) private var tablet
    private var metrics:GridMetrics{tablet.grid}
    /// 56 · Wider track headers hold M and S; landscape shows full names. 61: 132/148 on the iPad shell.
    private var gutter:CGFloat{CGFloat(metrics.labelColumn(width:Double(viewport.width),height:Double(viewport.height)))}
    private let formBandHeight:CGFloat=34
    @Environment(\.studioDensity) private var density
    /// U15: VoiceOver users get the song as a table above the grid.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    /// 66 · J: what each chord tile's bar sounds like, for VoiceOver, and the harmony lane's rotors.
    @State private var speech=GridSpeechCache()
    @Namespace private var chordRotor
    /// U39: compact lanes are a little lower, large ones a little taller.
    /// 61: the iPad shell keeps the design's lane heights (only the density factor applies).
    private var laneScale:CGFloat{CGFloat(metrics.laneScale(viewportHeight:Double(viewport.height)))*(1+(CGFloat(density.spacing)-1)/2)}
    /// 57 · Landscape keeps chords, drums and bass in view without scrolling (iPhone; the iPad has the height).
    private var landscape:Bool{metrics.compactsInLandscape && viewport.width>viewport.height}
    private var harmonyHeight:CGFloat{landscape ? 84:CGFloat(metrics.harmonyLane)*laneScale}
    private var drumHeight:CGFloat{landscape ? 64:CGFloat(metrics.drumLane)*laneScale}
    private var bassHeight:CGFloat{landscape ? 52:CGFloat(metrics.bassLane)*laneScale}
    private var melodyHeight:CGFloat{landscape ? 44:CGFloat(metrics.melodyLane)*(1+(CGFloat(density.spacing)-1)/2)}
    private var showsRootBassLane: Bool {
        let tracks = session.displayProject.tracks
        return tracks.contains { $0.role == .bass } || !tracks.contains { $0.role == .melody }
    }
    private var musicHeight:CGFloat{harmonyHeight+drumHeight+(showsRootBassLane ? bassHeight : 0)+CGFloat(session.displayProject.tracks.filter{$0.role == .melody}.count+(session.displayProject.audioTracks?.count ?? 0))*melodyHeight}
    private var editingLocked:Bool{session.performance.contextActive || session.recording || session.armed || pinchReference != nil}
    /// 65 · A sheet lies over the bars (the chord editor is one on the iPhone; the iPad's inspector column leaves
    /// them in view): the playhead is drawn at the read rate and the follow waits, so a part playing behind a
    /// sheet does not redraw and scroll the Grid every display frame.
    private var gridCovered:Bool{session.sheet != nil || clipSelection != nil || showClipList || (selection != nil && !tablet.inspectorIsColumn)}
    private var hasMusicalEvents:Bool {
        session.displayProject.patterns.contains{!$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty}
    }
    private var timelineBars:Int {
        let base=session.displayProject.length/barTicks
        let resized=resizeDraft.map{($0.start+$0.length+barTicks-1)/barTicks} ?? 0
        return clipMode ? min(64,max(base+4,resized)):base
    }
    var body: some View {
        gridBody.contrast(gridContrast ? 1.35 : 1).saturation(gridContrast ? 1.15 : 1).renameAlert("Rename section",item:$renamingSection,text:$renameText,limit:120){id,name in
            session.edit{p in if let i=p.sections.firstIndex(where:{$0.id==id}){p.sections[i].name=name}}
        }
    }
    private var gridBody: some View {
        GeometryReader{geometry in
                ScrollView(.vertical,showsIndicators:false){
                    VStack(alignment:.leading,spacing:0){
                        arrangementHeader
                        // 57 · In landscape the parts band above the bars selects parts, saving this row.
                        if !landscape{sectionChips}
                        // 54: a lesson's exercise or a teacher's assignment, ticked as chords are written.
                        if session.project.harmonyAssignment != nil{AssignmentCheckCard(session:session).padding(.horizontal,16).padding(.bottom,10)}
                        // 66 · K: the first run's card over the loop it plays (starters, Play, more ways to start).
                        if FirstRun.shared.shows(session.project){FirstRunCard(session:session).padding(.horizontal,16).padding(.bottom,10)}
                        if !hasMusicalEvents{emptyProjectGuide.padding(.horizontal,16).padding(.bottom,14)}
                        else if session.quickTrackFresh{QuickTrackCard(session:session).padding(.horizontal,16).padding(.bottom,10)}
                        else if ProcessInfo.processInfo.arguments.contains("--next-step"){NextStepCard(session:session).padding(.horizontal,16).padding(.bottom,10)}
                        if StudioTips.enabled && !FirstRun.shared.shows(session.project){MomentTipRail(showing:$momentTipShowing).padding(.horizontal,16).padding(.bottom,momentTipShowing ? 10:0)}
                        if !momentTipShowing{CoachTipBanner(tips:[.pinchGrid,.renameSection,.undoHistory]).padding(.horizontal,16).padding(.bottom,10)}
                        if voiceOverOn || ProcessInfo.processInfo.arguments.contains("--voiceover-table"){GridAccessibleTable(session:session).padding(.horizontal,16).padding(.bottom,10)}
                        if clipMode{clipControls.padding(.horizontal,16).padding(.bottom,8)}
                        HStack(spacing:0){
                            VStack(spacing:0){fitPartButton.frame(height:clipMode ? 28:formBandHeight+28);trackLabel(.harmony,height:harmonyHeight);trackLabel(.drums,height:drumHeight);if showsRootBassLane { trackLabel(.bass,height:bassHeight) };ForEach(session.displayProject.tracks.filter{$0.role == .melody}){track in melodyTrackLabel(track)};ForEach(Array((session.displayProject.audioTracks ?? []).enumerated()),id:\.element.id){lane,track in audioTrackLabel(track,lane:lane)}}.frame(width:gutter)
                            ScrollView(.horizontal,showsIndicators:true){ZStack(alignment:.topLeading){
                                timeline
                                // 66: the bars an AI proposal changes, outlined while its preview is open (report #47).
                                AIDiffGridOutline(barWidth:barWidth,top:clipMode ? 0:formBandHeight,height:musicHeight)
                                // 65: drawn every display frame between audio reads; each frame moves the follow-scroll.
                                // Under a sheet, at the read rate and without the follow.
                                GridPlayhead(audio:session.audio,barWidth:barWidth,height:musicHeight,top:clipMode ? 0:formBandHeight,
                                             end:Double(session.loopRange.upperBound),covered:gridCovered){tick,time in followFrame(tick:tick,time:time)}
                            }.frame(width:CGFloat(timelineBars)*barWidth)}
                                .scrollPosition($timelinePosition)
                                .onScrollGeometryChange(for:TimelineGeometry.self){geometry in
                                    TimelineGeometry(offset:geometry.contentOffset.x+geometry.contentInsets.leading,viewportWidth:geometry.containerSize.width,contentWidth:geometry.contentSize.width)
                                }action:{_,geometry in observeTimeline(geometry)}
                                .onScrollPhaseChange{_,phase in
                                    if pinchReference==nil,phase == .interacting{pendingZoom=nil}
                                    // 65: a hand on the bars takes them from the follow until playback starts again.
                                    follow.touching=phase == .tracking || phase == .interacting || phase == .decelerating
                                    if phase == .interacting || phase == .decelerating{follow.motion.hold()}
                                }
                                .simultaneousGesture(MagnifyGesture().updating($pinchActive){_,active,_ in active=true}.onChanged{value in
                                    zoomTimeline(magnification:value.magnification,anchor:value.startAnchor.x)
                                }.onEnded{_ in
                                    GridZoomDiagnostics.shared.finish(viewportWidth:Double(timelineGeometry.viewportWidth),offset:Double(timelineGeometry.offset),contentWidth:Double(timelineGeometry.contentWidth),barCount:timelineBars)
                                    pinchReference=nil
                                })
                                .onChange(of:pinchActive){_,active in if !active{pinchReference=nil}}
                                .accessibilityIdentifier("grid.timeline")
                        }
                    }
                }
                // Musician feedback: while two fingers zoom the timeline the page must not drift
                // vertically. Zoom positions the timeline programmatically, so user scrolling
                // can pause for the gesture.
                .scrollDisabled(pinchActive || pinchReference != nil)
                // 58-LG: dense lanes keep a crisp border where they pass under the floating panels.
                .scrollEdgeEffectStyle(.hard,for:.all)
                .modifier(GridFloats(panels:bottomPanels,catching:catchButton))
            .onAppear{configureViewport(geometry.size)}.onChange(of:geometry.size){_,size in cancelTimelineGesture();configureViewport(size)}.onChange(of:session.project.id){_,_ in
                cancelTimelineGesture();zoomed=false;detailBarWidth=nil;timelinePosition.scrollTo(edge:.leading);configureViewport(geometry.size)
            }.onChange(of:session.audio.playing){_,playing in if playing{follow.motion.resume()};follow.catchPlayhead.reset();catchShown=false}.onChange(of:gridCovered){_,covered in if !covered{follow.motion.reacquire()}}.onChange(of:session.displayProject.length){_,_ in cancelTimelineGesture();configureViewport(geometry.size)}.onChange(of:clipMode){_,mode in cancelTimelineGesture();if !mode{selecting=false;picked=[]};if detailBarWidth != nil{configureViewport(geometry.size)}}
            .onChange(of:session.project.revision){_,_ in let existing=Set(session.project.tracks.flatMap(\.clips).map(\.id));picked.formIntersection(existing);if let selected=barSelection,selected.upperBound>=session.project.length/barTicks{barSelection=nil}}
        }.onChange(of:session.pendingTourChord){_,pending in if pending{openTourChord()}}
        .onAppear{if session.pendingTourChord{openTourChord()}}
        // 61 · I: the iPhone's sheet; beside the canvas as the inspector from a 1,000 pt iPad window (`luzPanel`).
        .luzPanel(item:$selection){selection in ChordEditor(session:session,selection:selection).presentationDetents([.large]).presentationDragIndicator(.visible).luzSheet(.content)}
        .onChange(of:tablet.requests){old,new in tabletRequest(old,new)}
            .sheet(item:$clipSelection,onDismiss:openPendingClipEditor){choice in ArrangementClipInspector(session:session,selection:choice){pendingClipEditor=choice;clipSelection=nil}.presentationDragIndicator(.visible).luzSheet(.content)}
            .sheet(isPresented:$showClipList,onDismiss:{if let choice=pendingClipInspector{pendingClipInspector=nil;clipSelection=choice}}){clipList}
    }
    /// 56 · Selected bars get their actions here, otherwise one hint; 57 · quick chord entry or the
    /// tools below. 58-LG: both float on glass in the scroll view's safeAreaBar; each slot keeps
    /// one glass identity, so a hint becomes the selection bar (and tools the chord entry) by morphing.
    /// 85: a container for each slot, and «…» in none. It once closed the app as it opened ("Attempting to morph a view that is not in
    /// the view hierarchy", UIKit of iOS 26) while its glass lay around it, with an identity, in one container with the rest. Why its
    /// view was gone is not known; it has no glass around it, no identity and no container now.
    private var bottomPanels:some View {
        // LuzGlass.gap between the shapes, not less: closer than the container's spacing they would look like one.
        // The gap under the rail is the rail's own padding: the hint rail is always in the stack
        // (so its settle task runs), and with no hint it must add no space above the tools.
        VStack(spacing:0){
            GlassEffectContainer(spacing:LuzGlass.spacing){
                Group{
                    if let barSelection{selectionActions(barSelection).padding(.bottom,LuzGlass.gap)}
                    else{HintRail(session:session,gap:LuzGlass.gap)}
                }.glassEffectID("grid.rail",in:gridGlass)
            }
            if quickChord==nil,dynamicType.isAccessibilitySize{largeToolsMenu}
            else{
                HStack(spacing:LuzGlass.gap){
                    GlassEffectContainer(spacing:LuzGlass.spacing){
                        Group{
                            if let cursor=quickChord{chordEntryBar(cursor)}
                            else{tools}
                        }.glassEffectID("grid.tools",in:gridGlass)
                    }
                    if quickChord==nil{moreMenu}
                }
            }
        }
        .padding(.horizontal,12).padding(.top,panelsTop).padding(.bottom,7)
        .modifier(TabletCentered())
        .modifier(GridGlassTransition())
        .animation(panelMotion,value:barSelection == nil)
    }
    /// The panels' own room above their glass.
    private let panelsTop:CGFloat=6
    /// 66 · «К плейхеду» floats just above the panels (it never changes their height or the bars' insets): `GridFloats`.
    private var catchButton:some View {
        ZStack{
            if catchShown{
                CatchPlayheadButton(ahead:catchAhead){catchPlayhead()}
                    .transition(.opacity.combined(with:.scale(scale:0.92)))
            }
        }
        .animation(reduceMotion ? nil:Luz.Motion.snap,value:catchShown)
        .frame(maxWidth:.infinity,alignment:.trailing)
        .padding(.horizontal,12).padding(.bottom,LuzGlass.gap-panelsTop)
        .modifier(TabletCentered())
        .modifier(GridGlassTransition())
    }
    private var panelMotion:Animation?{
        guard !Luz.uiTesting else{return nil}
        return Luz.Motion.glass(barSelection == nil ? Luz.Motion.glassOut:Luz.Motion.glassIn,reduceMotion:reduceMotion)
    }
    private var emptyProjectGuide:some View {
        VStack(alignment:.leading,spacing:8){
            Text("No notes yet. Add a chord or play a beat to hear your idea.").font(.callout).foregroundStyle(Color.muted).accessibilityIdentifier("grid.empty-state")
            // 60: "Whole song" first and lime (a new project); Claude and the builder go quiet below it.
            Button { session.openWholeSong() } label: {
                Label(WS.t("Whole song"), systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(StudioActionStyle()).accessibilityIdentifier("grid.empty-whole-song")
            // 59: describe the song to Claude (genre, mood, parts), beside the offline builder;
            // one row, so the first chord and the beat stay where they were.
            if dynamicType.isAccessibilitySize {
                VStack(spacing: 8) { emptyClaudeButton; emptyBuilderButton }
            } else {
                HStack(spacing: 10) { emptyClaudeButton; emptyBuilderButton }
            }
            HStack(spacing:10){
                Button{addFirstChord()}label:{Label("Add first chord",systemImage:"plus").frame(maxWidth:.infinity,minHeight:44)}.accessibilityIdentifier("grid.empty-chord")
                Button{session.tab=1}label:{Label("Play a beat",systemImage:"square.grid.2x2.fill").frame(maxWidth:.infinity,minHeight:44)}.accessibilityIdentifier("grid.empty-jam")
            }.buttonStyle(StudioQuietButtonStyle()).font(.subheadline.weight(.medium)).foregroundStyle(Color.mint)
            HStack(spacing:10){
                Button{session.presentEditor(.chordImport)}label:{Label("Chords from a song or photo",systemImage:"camera.viewfinder").lineLimit(2).frame(maxWidth:.infinity,minHeight:44)}
                    .accessibilityIdentifier("grid.empty-chord-import")
                // 60: start from a note loop (group R).
                Button{session.presentEditor(.loops)}label:{Label(LoopsText.string("Start from a loop"),systemImage:"square.stack.3d.down.right").lineLimit(2).frame(maxWidth:.infinity,minHeight:44)}
                    .accessibilityIdentifier("grid.empty-loops")
            }.buttonStyle(StudioQuietButtonStyle()).font(.subheadline.weight(.medium)).foregroundStyle(Color.mint)
            // 66 · K: teach by doing: three progressions in the song's key, heard with one tap.
            if StarterProgressionRow.enabled{StarterProgressionRow(session:session)}
        }.padding(12).modifier(StudioSurface()).disabled(editingLocked)
    }
    private var emptyClaudeButton:some View {
        Button { session.openComposer() } label: {
            Label("Compose with Claude", systemImage: "sparkles").lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("grid.empty-claude")
    }
    private var emptyBuilderButton:some View {
        Button { session.openTrackBuilder() } label: {
            Label("New track from a description", systemImage: "music.note.list").lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("grid.new-from-description")
    }
    /// U11 · The tour asked for a chord: open it once Grid has settled on screen.
    private func openTourChord(){
        session.pendingTourChord=false
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){openFirstChord()}
    }
    /// U11 · "Show me" on the chord step opens the first chord of this section.
    private func openFirstChord(){
        guard let track=session.project.tracks.first(where:{$0.role == .harmony}),
              let clip=track.clips.first(where:{$0.start<session.section.start+session.section.length && $0.start+$0.length>session.section.start}) ?? track.clips.first,
              let pattern=session.project.patterns.first(where:{$0.id==clip.patternID}) else{addFirstChord();return}
        guard let event=pattern.chords.sorted(by:{$0.tick<$1.tick}).first else{addFirstChord();return}
        selection=ChordSelection(id:event.id,patternID:pattern.id,tick:event.tick,chord:event.chord,duration:event.duration)
    }
    private func addFirstChord(){
        guard let track=session.project.tracks.first(where:{$0.role == .harmony}),
              let clip=track.clips.first(where:{$0.start<session.section.start+session.section.length && $0.start+$0.length>session.section.start}),
              let pattern=session.project.patterns.first(where:{$0.id==clip.patternID}) else{return}
        let local=(max(clip.start,session.section.start)-clip.start+clip.offset)%pattern.length
        selection=ChordSelection(id:UUID(),patternID:pattern.id,tick:local,
                                 chord:Chord(root:session.project.keyRoot,quality:session.project.minor ? .minor:.major),
                                 duration:min(barTicks,pattern.length-local))
    }
    private func configureViewport(_ size:CGSize){
        viewport=size
        // 65: the whole-song overview stays whole through a rotation, a resize or an edit of the song's length.
        if detailBarWidth != nil,size.width>gutter{barWidth=CGFloat(TimelineZoom.fitWidth(viewportWidth:Double(size.width-gutter),barCount:timelineBars));return}
        // Up to 4 bars on the iPhone (8 and 16 on the iPad shell, at least 72 pt each): `GridMetrics.fittedBarWidth`.
        if !zoomed,size.width>gutter{barWidth=CGFloat(TimelineZoom.clampedWidth(metrics.fittedBarWidth(viewportWidth:Double(size.width),labelColumn:Double(gutter),songBars:session.displayProject.length/barTicks)))}
    }
    private func cancelTimelineGesture(){
        pinchReference=nil;pendingZoom=nil;resizeDraft=nil
    }
    /// 61 · I: the menu bar's requests on the iPad shell (never on the iPhone): ⌘I opens the first chord of the part
    /// in the inspector or closes it, ⌘+ and ⌘− zoom the bars, ⌫ deletes the selected clips. 66: 1–7 write chords.
    private func tabletRequest(_ old:TabletRequests,_ new:TabletRequests){
        if new.inspector != old.inspector,tablet.inspectorIsColumn{if selection != nil{selection=nil}else if !editingLocked{openFirstChord()}}
        if new.zoomIn != old.zoomIn{zoomBars(by:1.25)}
        if new.zoomOut != old.zoomOut{zoomBars(by:0.8)}
        if new.deleteClip != old.deleteClip,selecting,!picked.isEmpty{batch(.delete)}
        if new.chord != old.chord{writeDegree(new.chordDegree)}
    }
    /// 66 · A number key (Chords menu, Hookpad's degree keys) writes the key's chord on that degree at the quick-entry
    /// cursor, which opens on the bar under the playhead; the cursor moves on, as after a chord button.
    private func writeDegree(_ degree:Int){
        guard !editingLocked,selection==nil,
              let chord=DegreeEntry.chord(degree:degree,keyRoot:session.project.keyRoot,minor:session.project.minor),
              let cursor=quickChord ?? DegreeEntry.start(playheadTick:Int(session.audio.tick),sections:session.project.sections).map({QuickChordCursor(sectionID:$0.sectionID,beat:$0.beat)})
        else{return}
        if quickChord==nil{withAnimation(Luz.Motion.snap){quickChord=cursor}}
        writeQuick(chord,at:cursor)
    }
    private func zoomBars(by factor:CGFloat){
        guard !editingLocked else{return}
        cancelTimelineGesture();zoomed=true;detailBarWidth=nil
        // 65: ⌘− zooms out until the whole song fits, as the pinch does.
        barWidth=CGFloat(TimelineZoom.clampedWidth(Double(barWidth*factor),viewportWidth:Double(timelineWidth),barCount:timelineBars))
    }
    /// 65 · The horizontal timeline's width: the laid-out one, or the view less the track headers before layout.
    private var timelineWidth:CGFloat{timelineGeometry.viewportWidth>0 ? timelineGeometry.viewportWidth:max(1,viewport.width-gutter)}
    /// 65 · Below the classic 68 pt the bars are a map of the song: parts by colour and short names, no
    /// per-part controls; a tap on a part zooms into it.
    private var mapMode:Bool{barWidth<CGFloat(TimelineZoom.minimumBarWidth)}
    /// 65 · The song is wider than the view (from the view's size, so scrolling never redraws the header).
    private var songOverflows:Bool{CGFloat(timelineBars)*barWidth>viewport.width-gutter+0.5}
    /// 65 · Andrey: "on long pieces there is no proper zooming out to see the structure as a map". One tap
    /// fits the whole song into the width; again, back to the bars as they were (at the playhead while it plays).
    private func toggleWholeSong(){
        guard pinchReference==nil else{return}
        cancelTimelineGesture();zoomed=true
        let available=timelineWidth
        if let detail=detailBarWidth {
            detailBarWidth=nil
            let tick=session.audio.playing ? session.audio.tick:Double(session.section.start)
            let maximum=max(0,CGFloat(timelineBars)*detail-available)
            let offset=min(maximum,max(0,CGFloat(tick)/CGFloat(barTicks)*detail-available*CGFloat(PlayheadFollow.restingAnchor)))
            setBarWidthAtOnce(detail)
            follow.motion.resume()
            scrollTimeline(to:offset,barWidth:detail)
        }else{
            detailBarWidth=barWidth
            withAnimation(reduceMotion ? nil:Luz.Motion.snap){barWidth=CGFloat(TimelineZoom.fitWidth(viewportWidth:Double(available),barCount:timelineBars))}
            DispatchQueue.main.async{timelinePosition.scrollTo(edge:.leading)}
        }
        Luz.Haptics.selection()
    }
    /// 65 · Each drawn playhead frame: the bars follow the playhead continuously (a page at a time with
    /// Reduce Motion). A scroll or a pinch by hand holds them until playback starts again or "Zoom back in";
    /// they also wait while a finger is on them, a drag is running or a zoom settles.
    private func followFrame(tick:Double,time:Double){
        // 66: automatic, or the bars stay where they are (Settings › Transport); «К плейхеду» either way.
        follow.motion.mode=followPlayhead ? .automatic:.off
        updateCatch(tick:tick,time:time)
        guard session.audio.playing,!gridCovered,!follow.touching,pinchReference==nil,pendingZoom==nil,resizeDraft==nil,targetTrack==nil,
              timelineGeometry.viewportWidth>0 else{return}
        let x=tick/Double(barTicks)*Double(barWidth)
        // A loop already in view never scrolls the bars (and comes round without a jump back).
        let end=Double(session.loopRange.upperBound)/Double(barTicks)*Double(barWidth)
        guard let next=follow.motion.step(playheadX:x,offset:Double(timelineGeometry.offset),viewportWidth:Double(timelineGeometry.viewportWidth),
                                          contentWidth:Double(timelineGeometry.contentWidth),time:time,pages:reduceMotion,end:end)else{return}
        var transaction=Transaction();transaction.animation=nil
        withTransaction(transaction){timelinePosition.scrollTo(x:CGFloat(next))}
    }
    /// 66 · «К плейхеду» while the song plays and the playhead is out of the visible bars (a loop wrap or a seek that
    /// the follow brings back at once never shows it: `CatchPlayhead` waits a moment).
    private func updateCatch(tick:Double,time:Double){
        let width=Double(timelineGeometry.viewportWidth),offset=Double(timelineGeometry.offset)
        let x=tick/Double(barTicks)*Double(barWidth)
        let visible=width<=0 || !session.audio.playing || gridCovered || PlayheadFollow.isVisible(playheadX:x,offset:offset,viewportWidth:width)
        let shows=follow.catchPlayhead.update(visible:visible,time:time)
        guard shows != catchShown else{return}
        catchAhead=PlayheadFollow.isAhead(playheadX:x,offset:offset,viewportWidth:width)
        catchShown=shows
    }
    /// 66 · The bars to the playhead, at its resting third; an automatic follow takes them again from there.
    private func catchPlayhead(){
        guard timelineGeometry.viewportWidth>0 else{return}
        let x=session.audio.tick/Double(barTicks)*Double(barWidth)
        let offset=PlayheadFollow.catchOffset(playheadX:x,viewportWidth:Double(timelineGeometry.viewportWidth),contentWidth:Double(timelineGeometry.contentWidth))
        follow.motion.resume();follow.catchPlayhead.reset();catchShown=false
        var transaction=Transaction();transaction.animation=nil
        withTransaction(transaction){timelinePosition.scrollTo(x:CGFloat(offset))}
        Luz.Haptics.selection()
    }
    private func zoomTimeline(magnification:CGFloat,anchor:CGFloat){
        guard timelineGeometry.viewportWidth>0 else{return}
        if pinchReference==nil {
            GridZoomDiagnostics.shared.begin(unitAnchorX:Double(anchor),viewportWidth:Double(timelineGeometry.viewportWidth),offset:Double(timelineGeometry.offset),contentWidth:Double(timelineGeometry.contentWidth),barWidth:Double(barWidth))
            resizeDraft=nil;zoomed=true;detailBarWidth=nil;follow.motion.hold()
            pinchReference=TimelineZoom(barWidth:Double(barWidth),offset:Double(timelineGeometry.offset),viewportWidth:Double(timelineGeometry.viewportWidth),anchorX:Double(anchor*timelineGeometry.viewportWidth),barCount:timelineBars)
        }
        guard let reference=pinchReference,let next=reference.position(magnification:Double(magnification))else{return}
        GridZoomDiagnostics.shared.observeRequest(magnification:Double(magnification),position:next,reference:reference)
        pendingZoom=next
        var transaction=Transaction();transaction.animation=nil
        withTransaction(transaction){barWidth=CGFloat(next.barWidth);timelinePosition.scrollTo(x:CGFloat(next.offset))}
    }
    private func observeTimeline(_ geometry:TimelineGeometry){
        timelineGeometry=geometry
        GridZoomDiagnostics.shared.acknowledge(viewportWidth:Double(geometry.viewportWidth),offset:Double(geometry.offset),contentWidth:Double(geometry.contentWidth),barCount:timelineBars)
        guard let target=pendingZoom,
              abs(geometry.contentWidth-CGFloat(timelineBars)*CGFloat(target.barWidth))<1 else{return}
        // A point request can clamp against the previous, narrower content.
        // Reapply only once layout has acknowledged the target content width.
        if abs(geometry.offset-CGFloat(target.offset))>0.5 {
            timelinePosition.scrollTo(x:CGFloat(target.offset))
        }else{pendingZoom=nil}
    }
    private var arrangementHeader:some View {
        HStack {
            SmallHeading(text:"ARRANGEMENT").modifier(ArrangementDragTraceValue())
            Spacer()
            Text("\(session.displayProject.length/barTicks) bars")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.muted)
                .modifier(GridZoomDiagnosticValue())
            // 65: the whole song in the width (a map of its parts), and back; only while the song is wider than the view.
            if songOverflows || detailBarWidth != nil {
                IconButton(symbol:"map",label:detailBarWidth == nil ? "Show the whole song":"Zoom back in",color:.muted,isOn:detailBarWidth != nil){toggleWholeSong()}
                    .disabled(pinchReference != nil).accessibilityIdentifier("grid.whole-song")
            }
            IconButton(symbol:clipMode ? "pianokeys":"rectangle.3.group",label:clipMode ? "Edit chords":"Arrange clips",color:clipMode ? .mint:.muted){clipMode.toggle()}
                .background(clipMode ? Color.mint.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))
                .accessibilityIdentifier("grid.mode.clips").accessibilityValue(LocalizedStringKey(clipMode ? "Clips":"Chords"))
            Button { session.presentEditor(.sections) } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Song form", systemImage: "rectangle.split.3x1")
                        .font(.caption.weight(.semibold)).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "rectangle.split.3x1")
                }
                .foregroundStyle(Color.mint)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityLabel("Edit song sections")
                .accessibilityIdentifier("sections.open")
        }.padding(.horizontal,16)
    }
    private var sectionChips:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:6) {
                ForEach(session.displayProject.sections){section in sectionChip(section)}
                Button{session.presentEditor(.sections)}label:{Image(systemName:"plus").frame(width:44,height:44).foregroundStyle(Color.muted)}
                    .buttonStyle(StudioQuietButtonStyle())
                // U22: loop only the selected section while working on it.
                Button{session.toggleFocus()}label:{Image(systemName:session.focused ? "scope":"circle.dashed").frame(width:44,height:44).foregroundStyle(session.focused ? Color.mint:Color.muted)}
                    .buttonStyle(StudioQuietButtonStyle()).disabled(editingLocked)
                    .accessibilityLabel(LocalizedStringKey(session.focused ? "Leave focus" : "Focus on this section"))
                    .accessibilityIdentifier("grid.focus")
            }.padding(.horizontal,16)
        }.padding(.bottom,8)
    }
    /// One tap selects the section; a second tap on it within 0.4 s renames it (U48).
    private func chipTapped(_ section:MusicDomain.Section,selected:Bool) {
        if selecting{pickSection(section);return}
        let now=Date()
        if let last=lastChipTap,last.id==section.id,now.timeIntervalSince(last.time)<0.4,!editingLocked {
            pendingRelease?.cancel();pendingRelease=nil
            lastChipTap=nil;renameText=section.name;renamingSection=section.id;return
        }
        lastChipTap=(section.id,now)
        // 65: a tap on the part that holds the loop lets the song play on (deselecting it, as Andrey expected);
        // it waits out the double-tap time so a rename never also lets go of the loop.
        if selected,session.partLoop != nil,!session.recording,!session.armed,!session.performance.contextActive {
            pendingRelease?.cancel()
            pendingRelease=Task{@MainActor in
                try? await Task.sleep(for:.milliseconds(420))
                guard !Task.isCancelled else{return}
                pendingRelease=nil;Luz.Haptics.selection();session.releaseLoop()
            }
            return
        }
        if !selected{Luz.Haptics.selection()};withAnimation(Luz.Motion.snap){session.select(section)}
    }
    private func sectionChip(_ section:MusicDomain.Section)->some View {
        let selected=session.section.id==section.id
        let looping=selected && session.partLoop != nil
        let tint=SongFormStyle.color(for:section)
        return Button{chipTapped(section,selected:selected)}label:{
            HStack(spacing:8) {
                // Luz: each section keeps its own colour; selection lifts the chip and outlines it.
                RoundedRectangle(cornerRadius:1,style:.continuous).fill(tint.opacity(selected ? 1:0.5)).frame(width:3,height:14)
                    .accessibilityHidden(true)
                Text(section.name).font(.system(.caption, weight: .semibold)).lineLimit(1)
                Text("\(section.start/barTicks+1)–\((section.start+section.length)/barTicks)")
                    .font(.system(.caption2, design: .monospaced)).opacity(selected ? 0.75:0.65)
            }.padding(.horizontal,12).frame(minHeight:44)
                .foregroundStyle(Color.studioText)
                .background(selected ? Color.lifted:Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
                .overlay{RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).strokeBorder(selected ? tint:Color.outline.opacity(0.65),lineWidth:selected ? 1.5:0.75)}
        }.buttonStyle(StudioQuietButtonStyle(radius:Luz.Radius.cell)).modifier(TabletHover()).accessibilityIdentifier("grid.section.\(section.id)")
            // 65: the part a loop holds says so, and how to let the song play on.
            .accessibilityValue(looping ? Text("Looping"):Text(verbatim:""))
            .accessibilityHint(looping ? Text("Tap again to let the song play on"):Text(verbatim:""))
            .simultaneousGesture(TapGesture(count:2).onEnded{guard !editingLocked else{return};pendingRelease?.cancel();pendingRelease=nil;lastChipTap=nil;renameText=section.name;renamingSection=section.id})
            .accessibilityAction(named:Text("Rename")){guard !editingLocked else{return};renameText=section.name;renamingSection=section.id}
            .accessibilityAddTraits(selected ? .isSelected:[])
            .modifier(ArrangementDragSource(payload:editingLocked ? nil:ArrangementDragPayload(project:session.project,sectionID:section.id).encoded()))
            .dropDestination(for:String.self){items,_ in session.reorderSection(drop:items,onto:section.id)}
    }
    @ViewBuilder private var clipControls:some View {
        if selecting{selectionBar}else{clipOptions}
    }
    /// U31 · The action bar for the selected clips: every action is one edit (one Undo).
    private var selectionBar:some View {
        HStack(spacing:4) {
            Text(String(format:NSLocalizedString("%lld selected",comment:"Selected clips"),Int64(picked.count))).font(.system(.caption,weight:.semibold)).monospacedDigit()
                .foregroundStyle(Color.studioText).accessibilityIdentifier("grid.select.count")
            Spacer(minLength:2)
            IconButton(symbol:"plus.square.on.square",label:"Duplicate",color:.mint){batch(.duplicate)}.disabled(picked.isEmpty).accessibilityIdentifier("grid.batch.duplicate")
            Menu{
                Button("One bar earlier",systemImage:"arrow.left"){batch(.move(bars:-1))}.accessibilityIdentifier("grid.batch.move.earlier")
                Button("One bar later",systemImage:"arrow.right"){batch(.move(bars:1))}.accessibilityIdentifier("grid.batch.move.later")
            }label:{Image(systemName:"arrow.left.and.right").font(StudioTypography.icon).frame(width:44,height:44)}
                .disabled(picked.isEmpty).accessibilityLabel("Move").accessibilityIdentifier("grid.batch.move")
            Menu{
                Button("Track colour"){batch(.color(nil))}
                ForEach(0..<ClipEditing.clipColorCount,id:\.self){index in
                    Button{batch(.color(index))}label:{Label(String(format:NSLocalizedString("Colour %lld",comment:"Clip colour"),Int64(index+1)),systemImage:"circle.fill")}
                        .tint(Color.clipPalette[index]).accessibilityIdentifier("grid.batch.color.\(index)")
                }
            }label:{Image(systemName:"paintpalette").font(StudioTypography.icon).frame(width:44,height:44)}
                .disabled(picked.isEmpty).accessibilityLabel("Colour").accessibilityIdentifier("grid.batch.color")
            IconButton(symbol:allPickedMuted ? "speaker.wave.2":"speaker.slash",label:allPickedMuted ? "Unmute":"Mute",color:.mint){batch(.mute(!allPickedMuted))}
                .disabled(picked.isEmpty).accessibilityIdentifier("grid.batch.mute")
            IconButton(symbol:"trash",label:"Delete",color:.record){batch(.delete)}.disabled(picked.isEmpty).accessibilityIdentifier("grid.batch.delete")
            Button("Done"){withAnimation(Luz.Motion.snap){selecting=false;picked=[]}}.font(.system(.caption,weight:.semibold)).frame(minHeight:44)
                .accessibilityIdentifier("grid.select.done")
        }.foregroundStyle(Color.mint)
    }
    private var allPickedMuted:Bool{
        let clips=session.project.tracks.flatMap(\.clips).filter{picked.contains($0.id)}
        return !clips.isEmpty && clips.allSatisfy{$0.muted == true}
    }
    private func batch(_ action:ClipBatchAction){
        guard !editingLocked,!picked.isEmpty else{return}
        let revision=session.project.revision
        session.edit{try ClipEditing.batch(action,ids:picked,in:&$0)}
        guard session.project.revision>revision else{return}
        Luz.Haptics.selection()
        switch action{
        case .delete,.duplicate: picked=[]
        default: break
        }
    }
    /// In select mode a section chip adds the clips that play in that section.
    private func pickSection(_ section:MusicDomain.Section){
        let range=section.start..<(section.start+section.length)
        let ids=session.project.tracks.filter{$0.role != .bass}.flatMap(\.clips).filter{$0.start<range.upperBound && $0.start+$0.length>range.lowerBound}.map(\.id)
        if Set(ids).isSubset(of:picked){picked.subtract(ids)}else{picked.formUnion(ids)}
        Luz.Haptics.selection()
    }
    private var clipOptions:some View {
        HStack(spacing:10) {
            Menu {
                Picker("Clip snap",selection:$clipSnap){Text("1 bar").tag(barTicks);Text("1 beat").tag(ppq);Text("1/16").tag(240)}
                Toggle("Copy on drag",isOn:$copyOnDrag)
                Button("Play whole song"){session.setLoop(enabled:false)}
            } label: {Label(LocalizedStringKey(copyOnDrag ? "Copy clips":"Move clips"),systemImage:copyOnDrag ? "plus.rectangle.on.rectangle":"hand.draw").font(.system(.caption2, weight: .medium)).frame(minHeight:44)}.accessibilityIdentifier("grid.clip.options")
            Spacer(minLength:4)
            Text(LocalizedStringKey(clipSnap==barTicks ? "1 bar":clipSnap==ppq ? "1 beat":"1/16")).font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.muted)
            IconButton(symbol:"list.bullet",label:"Clip list",color:.mint){showClipList=true}.accessibilityIdentifier("grid.clips.list")
            Button{withAnimation(Luz.Motion.snap){selecting=true;picked=[]}}label:{Label("Select",systemImage:"checkmark.circle").font(.system(.caption,weight:.semibold)).frame(minHeight:44)}
                .disabled(editingLocked).accessibilityIdentifier("grid.select")
        }.foregroundStyle(Color.mint)
    }
    private var clipTimeline:some View {
        // 84: compiled once per musical change, as in the chord lanes (a pinch or a clip's corner redraws this every frame).
        let project=session.displayProject,notes=compiled.notes(project)
        return VStack(spacing:0) {
            ruler
            if let track=project.tracks.first(where:{$0.role == .harmony}) {clipLane(track,height:harmonyHeight,notes:notes)}
            if let track=project.tracks.first(where:{$0.role == .drums}) {clipLane(track,height:drumHeight,notes:notes)}
            if showsRootBassLane {
            bassLane.overlay(alignment:.bottomLeading){Text("Root bass follows harmony").font(.system(.caption2)).foregroundStyle(Color.muted).padding(8)}
                .dropDestination(for:String.self){items,_ in
                    guard let track=project.tracks.first(where:{$0.role == .bass}) else{session.message=ClipEditingError.derivedBass.localizedDescription;return false}
                    return dropClip(items,on:track.id,at:.zero)
                }
            }
            ForEach(project.tracks.filter{$0.role == .melody}){track in clipLane(track,height:melodyHeight,notes:notes)}
        }
    }
    private func clipLane(_ track:Track,height:CGFloat,notes:[CompiledNote])->some View {
        let index=session.displayProject.tracks.firstIndex(where:{$0.id==track.id}) ?? -1
        let rendered=notes.filter{$0.track==index}
        return ZStack(alignment:.topLeading) {
            gridBackground(height:height).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded{value in
                guard !editingLocked else{return}
                let tick=max(0,min(songTickLimit-clipSnap,Int(value.location.x/barWidth*CGFloat(barTicks))/clipSnap*clipSnap))
                session.edit{try ClipEditing.create(on:track.id,start:tick,length:barTicks,snap:clipSnap,in:&$0)}
            })
            if targetTrack==track.id {Rectangle().fill(Color.mint.opacity(0.09)).allowsHitTesting(false)}
            ForEach(track.clips){clip in clipBlock(track:track,clip:clip,height:height,notes:rendered)}
        }.frame(width:CGFloat(timelineBars)*barWidth,height:height)
            // The drop host contains distinct clip controls. It must not absorb
            // their accessibility frames into its lane-wide UIKit host view.
            .accessibilityElement(children:.contain)
            .dropDestination(for:String.self,action:{items,point in dropClip(items,on:track.id,at:point)},isTargeted:{targeted in
                ArrangementDragDiagnostics.record("drop targeted track=\(track.id) targeted=\(targeted)")
                if targeted{targetTrack=track.id}else if targetTrack==track.id{targetTrack=nil}
            })
    }
    private func clipBlock(track:Track,clip:Clip,height:CGFloat,notes:[CompiledNote])->some View {
        let draft=resizeDraft?.payload.objectID==clip.id ? resizeDraft:nil
        let visibleLength=draft?.length ?? clip.length
        let width=max(4,CGFloat(visibleLength)/CGFloat(barTicks)*barWidth-6)
        let clipHeight=max(44,height-12)
        let corner=ArrangementClipTouchLayout.resizeCorner(in:CGRect(x:0,y:0,width:width,height:clipHeight))
        return ZStack(alignment:.bottomTrailing) {
            ArrangementClipFace(notes:notes,track:track,clip:clip,width:width,height:clipHeight,resizing:draft != nil,selected:picked.contains(clip.id))
                .background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
                .overlay{if draft == nil{PlayingHighlight(audio:session.audio,range:clip.start..<(clip.start+clip.length),color:Color.track(track.role),fill:false)}}
                .allowsHitTesting(false).accessibilityHidden(true)
            if let corner {
                Image(systemName:"line.3.horizontal").font(.system(.caption2, weight: .semibold)).rotationEffect(.degrees(90)).foregroundStyle(Color.track(track.role))
                    .frame(width:corner.width,height:corner.height)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            ArrangementClipControl(label:track.displayName,value:String(format:NSLocalizedString("%.2f bars",comment:"Clip length"),Double(clip.length)/Double(barTicks)),hint:"\(NSLocalizedString("Clip position",comment:"Song timeline position")): \(MusicalPosition(tick:clip.start).arrangementAccessibilityDescription)",identifier:"grid.clip.\(clip.id)",enabled:!editingLocked,makePayload:{point in
                guard !selecting,!editingLocked,resizeDraft==nil,clipSelection==nil,selection==nil,!showClipList,session.sheet==nil else{
                    ArrangementDragDiagnostics.record("payload rejected locked=\(editingLocked) resizing=\(resizeDraft != nil) inspector=\(clipSelection != nil) chordEditor=\(selection != nil) list=\(showClipList) sheet=\(String(describing:session.sheet))")
                    return nil
                }
                guard let current=session.project.tracks.first(where:{$0.id==track.id})?.clips.first(where:{$0.id==clip.id})else{
                    ArrangementDragDiagnostics.record("payload rejected missing clip=\(clip.id)");return nil
                }
                let offset=max(0,min(current.length-1,Int(point.x/barWidth*CGFloat(barTicks))))
                ArrangementDragDiagnostics.record("payload clip=\(clip.id) revision=\(session.project.revision) anchor=\(point) grabOffset=\(offset) start=\(current.start) length=\(current.length) barWidth=\(barWidth)")
                return ArrangementDragPayload(project:session.project,trackID:track.id,clipID:clip.id,grabOffset:offset).encoded()
            },resize:{state,translation in
                guard !selecting else{return}
                resizeClip(trackID:track.id,clipID:clip.id,state:state,translation:translation)
            },activate:{
                if selecting{
                    if picked.contains(clip.id){picked.remove(clip.id)}else{picked.insert(clip.id)}
                    Luz.Haptics.selection()
                }else{clipSelection=ClipEditorSelection(trackID:track.id,clipID:clip.id)}
            },dragEnded:{
                // 84: the lane is not told when a drag over it is cancelled; it stayed lit, and the bars no longer followed the playhead.
                targetTrack=nil
            }).frame(width:width,height:clipHeight)
        }.frame(width:width,height:clipHeight)
            .modifier(TabletHover())
            .offset(x:CGFloat(clip.start)/CGFloat(barTicks)*barWidth+3,y:6)
            .allowsHitTesting(!editingLocked)
    }
    private func resizeClip(trackID:UUID,clipID:UUID,state:UIGestureRecognizer.State,translation:CGFloat){
        guard !editingLocked,let clip=session.project.tracks.first(where:{$0.id==trackID})?.clips.first(where:{$0.id==clipID})else{resizeDraft=nil;return}
        guard state == .began || state == .changed || state == .ended else{if state == .cancelled || state == .failed{resizeDraft=nil};return}
        if state == .began{resizeDraft=ClipResizeDraft(payload:.init(project:session.project,trackID:trackID,clipID:clipID),originalLength:clip.length,length:clip.length,start:clip.start)}
        // A pinch/rotation can invalidate an unfinished resize. Later changed
        // or ended callbacks from that old pan must not recreate its draft.
        guard var current=resizeDraft,current.payload.objectID==clipID else{return}
        let ticks=Double(current.originalLength)+Double(translation/barWidth)*Double(barTicks)
        let bounded=max(Double(clipSnap),min(Double(songTickLimit-current.start),ticks))
        current.length=(try? ClipEditing.snapped(Int(bounded),step:clipSnap)) ?? clip.length
        if state == .ended {
            resizeDraft=nil;guard current.length != current.originalLength else{return}
            let snap=clipSnap;session.edit{try ClipEditing.resize(current.payload,length:current.length,snap:snap,in:&$0)}
        }else{resizeDraft=current}
    }
    private func dropClip(_ items:[String],on trackID:UUID,at point:CGPoint)->Bool {
        ArrangementDragDiagnostics.record("drop received track=\(trackID) point=\(point) count=\(items.count) locked=\(editingLocked)")
        guard !editingLocked,items.count==1 else{return false}
        do {
            let payload=try ArrangementDragPayload.decode(items[0])
            guard payload.kind == .clip else{throw ClipEditingError.invalidDrag}
            let raw=Double((point.x-3)/barWidth)*Double(barTicks)-Double(payload.grabOffset)
            let tick=max(0,min(songTickLimit,Int(raw)))
            let copy=copyOnDrag,snap=clipSnap
            ArrangementDragDiagnostics.record("drop clip=\(payload.objectID) revision=\(payload.revision)/\(session.project.revision) point=\(point) grabOffset=\(payload.grabOffset) raw=\(raw) bounded=\(tick) snapped=\(String(describing:try? ClipEditing.snapped(tick,step:snap))) copy=\(copy)")
            if !copy,payload.sourceTrackID==trackID,let track=session.project.tracks.first(where:{$0.id==trackID}),let clip=track.clips.first(where:{$0.id==payload.objectID}),try ClipEditing.snapped(tick,step:snap)==clip.start{
                try payload.validate(in:session.project,kind:.clip);ArrangementDragDiagnostics.record("drop result valid-no-op clip=\(payload.objectID)");return true
            }
            var applied=false
            session.edit{project in if copy{try ClipEditing.copy(payload,to:trackID,start:tick,snap:snap,in:&project)}else{try ClipEditing.move(payload,to:trackID,start:tick,snap:snap,in:&project)};applied=true}
            ArrangementDragDiagnostics.record("drop result applied=\(applied) revision=\(session.project.revision) clip=\(payload.objectID)")
            return applied
        } catch {ArrangementDragDiagnostics.record("drop rejected error=\(error.localizedDescription)");session.message=error.localizedDescription;return false}
    }
    private func openPendingClipEditor() {
        guard let choice=pendingClipEditor else{return};pendingClipEditor=nil
        guard let track=session.project.tracks.first(where:{$0.id==choice.trackID}),let clip=track.clips.first(where:{$0.id==choice.clipID}),let pattern=session.project.patterns.first(where:{$0.id==clip.patternID})else{session.message=ClipEditingError.missing.localizedDescription;return}
        if track.role == .melody {session.openNotes(track.id,clipID:clip.id)}
        else if track.role == .drums {session.openDrumClip(clip.id)}
        else if track.role == .harmony {
            clipMode=false
            let event=pattern.chords.sorted{$0.tick<$1.tick}.first
            selection=ChordSelection(id:event?.id ?? UUID(),patternID:pattern.id,tick:event?.tick ?? 0,chord:event?.chord ?? Chord(root:session.project.keyRoot,quality:session.project.minor ? .minor:.major),duration:event?.duration ?? barTicks)
        }
    }
    private var clipList:some View {
        NavigationStack {
            clipListContents.navigationTitle("Clip list")
                .toolbar{ToolbarItem(placement:.cancellationAction){SheetCloseButton(id: "grid.clips.close"){showClipList=false}}}
        }.tint(.mint)
    }
    private var clipListContents:some View {
        let tracks=session.project.tracks
        return List{ForEach(tracks){track in clipListSection(track)}}
    }
    private func clipListSection(_ track:Track)->some View {
        let clips=track.clips.sorted{$0.start<$1.start}
        return SwiftUI.Section {
            if track.role != .bass{ForEach(clips){clip in clipListRow(trackID:track.id,clip:clip)}}
            addClipButton(track)
            if track.role == .bass{Text("Root bass follows harmony and cannot hold independent clips.").font(.caption).foregroundStyle(Color.muted)}
        } header:{Text(track.displayName)}
    }
    private func addClipButton(_ track:Track)->some View {
        let label=String(format:NSLocalizedString("Add clip to %@",comment:"Create a clip on a track"),track.displayName)
        return Button{addClip(on:track)}label:{
            Label("Add clip",systemImage:"plus").frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityIdentifier("grid.clip.add.\(track.role.rawValue).\(track.id)")
            .disabled(track.role == .bass || editingLocked)
    }
    private func clipListRow(trackID:UUID,clip:Clip)->some View {
        let position=MusicalPosition(tick:clip.start)
        let length=String(format:NSLocalizedString("%.2f bars",comment:"Clip length"),Double(clip.length)/Double(barTicks))
        return Button {
            pendingClipInspector=ClipEditorSelection(trackID:trackID,clipID:clip.id)
            showClipList=false
        } label:{
            HStack{Text(position.description);Spacer();Text(length).foregroundStyle(Color.muted)}.frame(minHeight:44)
        }.accessibilityIdentifier("grid.clip.list.\(clip.id)")
            .accessibilityLabel(Text("Clip position"))
            .accessibilityValue("\(position.arrangementAccessibilityDescription), \(length)")
    }
    private func nextFreeClipStart(on track:Track)->Int? {
        var start=0
        for clip in track.clips.sorted(by:{$0.start<$1.start}) {
            if start+barTicks<=clip.start{return start}
            let end=clip.start+clip.length
            if end>start{start=((end+clipSnap-1)/clipSnap)*clipSnap}
        }
        return start+barTicks<=songTickLimit ? start:nil
    }
    private func addClip(on track:Track){
        guard !editingLocked,track.role != .bass else{return}
        guard let start=nextFreeClipStart(on:track)else{
            session.message=NSLocalizedString("There is no room for another clip. Shorten or move an existing clip first.",comment:"Arrangement clip creation")
            return
        }
        let existing=Set(track.clips.map(\.id)),revision=session.project.revision
        session.edit{try ClipEditing.create(on:track.id,start:start,length:barTicks,snap:clipSnap,in:&$0)}
        guard session.project.revision>revision,
              let created=session.project.tracks.first(where:{$0.id==track.id})?.clips.first(where:{!existing.contains($0.id)})else{return}
        pendingClipInspector=ClipEditorSelection(trackID:track.id,clipID:created.id)
        showClipList=false
    }
    // 66 · Design #24 and HIG Toolbars (December 2026 report): the Grid's toolbar in the shell's glass vocabulary.
    // Two groups a fixed gap apart (what ToolbarSpacer(.fixed) does in a system bar): the labelled tools share one
    // glass shape, the symbol-only More has its own, so text and symbols never share a group. No prominent item
    // here: the studio's one prominent action is Play in the transport (Luz: one lime action a screen).
    private var tools:some View {
        HStack(spacing:2){
            Button{session.openBacking()}label:{Label("Backing",systemImage:"square.stack.3d.up").frame(maxWidth:.infinity,minHeight:44)}.accessibilityIdentifier("backing.open")
            Button{session.presentEditor(.harmony)}label:{Label("Harmony",systemImage:"wand.and.stars").frame(maxWidth:.infinity,minHeight:44)}.accessibilityLabel("Harmony lab").accessibilityIdentifier("harmony.open")
            Button{session.openNotes()}label:{Label("Notes",systemImage:"pianokeys").frame(maxWidth:.infinity,minHeight:44)}.accessibilityLabel("Open piano roll").accessibilityIdentifier("notes.open")
            // 59: Claude by name: edits and new songs in words (exact commands stay on this iPhone).
            Button{session.presentEditor(.assistant)}label:{Label("Claude",systemImage:"sparkles").frame(maxWidth:.infinity,minHeight:44)}.accessibilityLabel("Claude: compose in words").accessibilityIdentifier("assistant.open")
        }.padding(.horizontal,4)
            // 58-LG: the tools float on glass; labels are hierarchical, lime is kept for Play.
            .luzGlass(in:RoundedRectangle(cornerRadius:Luz.Radius.surface,style:.continuous))
            .buttonStyle(StudioQuietButtonStyle()).font(.system(.caption2, weight: .medium)).lineLimit(1).minimumScaleFactor(1).foregroundStyle(.primary)
    }
    /// 66: «…», a symbol without a border (HIG), on its own glass circle. 85: the glass lies behind the menu, not around it: the menu's
    /// own view stays where it is whatever the glass does (`bottomPanels`).
    private var moreMenu:some View {
        GridToolsMenu(session:session,rootBass:showsRootBassLane,large:false).equatable()
            .buttonStyle(StudioQuietButtonStyle()).font(.system(.caption2, weight: .medium)).foregroundStyle(.primary)
            .background{Color.clear.luzGlass(in:Circle()).allowsHitTesting(false).accessibilityHidden(true)}
    }
    private var largeToolsMenu:some View {
        GridToolsMenu(session:session,rootBass:showsRootBassLane,large:true).equatable()
            .font(.headline).foregroundStyle(.primary)
            .background{Color.clear.luzGlass(in:RoundedRectangle(cornerRadius:Luz.Radius.surface,style:.continuous)).allowsHitTesting(false).accessibilityHidden(true)}
    }
    func trackLabel(_ role: TrackRole,height: CGFloat)->some View {
        let index=session.displayProject.tracks.firstIndex(where:{$0.role == role})
        return VStack(alignment:.leading,spacing:4){
            Button{if role == .harmony{session.presentEditor(.harmony)}else if role == .bass {session.presentEditor(.bass)}else if role == .drums{session.tab=1}}
            label:{
                VStack(alignment:.leading,spacing:6){
                    Image(systemName:role == .harmony ? "pianokeys":role == .drums ? "square.grid.2x2":"waveform")
                        .font(.system(.subheadline, weight: .medium)).foregroundStyle(Color.track(role))
                    Text(LocalizedStringKey(gutter>80 ? (role == .harmony ? "Chords":role == .drums ? "Drums":"Bass") : (role == .harmony ? "HARM":role == .drums ? "DRUM":"BASS")))
                        .font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.studioText).lineLimit(gutter>120 ? 2:1)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier(role == .bass ? "bass.open":"grid.track.\(role.rawValue)")
                // 60: the session player of this track (group R).
                .contextMenu{if let player=PlayerRole(trackRole:role){Button(PlayersText.string("Player…"),systemImage:"person.fill"){session.openPlayer(player)}.accessibilityIdentifier("grid.player.\(player.rawValue)")};if role == .drums{Button("Groove…",systemImage:"waveform.path"){session.presentEditor(.drumTouch)}.accessibilityIdentifier("grid.groove")}}
            if let index{muteSoloRow(index:index)}
        }.padding(.leading,8).padding(.trailing,10).frame(width:gutter,height:height,alignment:.leading)
            .background(Color.ink)
            .overlay(alignment:.trailing){TrackLevelBar(audio:session.audio,meter:index.map(EngineMeter.bus),color:Color.track(role)).padding(.vertical,12)}
            .overlay(alignment:.bottom){Rectangle().fill(Color.outline.opacity(0.4)).frame(height:0.5)}
    }
    private func melodyTrackLabel(_ track:Track)->some View {
        let index=session.displayProject.tracks.firstIndex(where:{$0.id==track.id})
        return VStack(alignment:.leading,spacing:2){
            Button{session.openNotes(track.id)}label:{
                Text(track.displayName).font(.system(.caption2, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(Color.mint).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(StudioQuietButtonStyle())
            if let index{muteSoloRow(index:index)}
        }.padding(.leading,6).padding(.trailing,10).frame(width:gutter,height:melodyHeight,alignment:.leading)
            .background(Color.ink)
            .overlay(alignment:.trailing){TrackLevelBar(audio:session.audio,meter:index.map(EngineMeter.bus),color:Color.mint).padding(.vertical,12)}
            .overlay(alignment:.bottom){Rectangle().fill(Color.outline.opacity(0.4)).frame(height:0.5)}
    }
    /// 56 · Mute and solo right on the track, the same switches as the mixer.
    private func muteSoloRow(index:Int)->some View {
        let track=session.displayProject.tracks[index]
        return HStack(spacing:4){
            switchButton("M",on:track.mute,color:Color.record,label:"Mute",id:"grid.mute.\(index)"){session.mixerImmediate{$0.tracks[index].mute.toggle()}}
            switchButton("S",on:track.solo,color:Color.mint,label:"Solo",id:"grid.solo.\(index)"){session.mixerImmediate{$0.tracks[index].solo.toggle()}}
        }
    }
    private func switchButton(_ title:String,on:Bool,color:Color,label:LocalizedStringKey,id:String,action:@escaping()->Void)->some View {
        Button(action:action){
            Text(verbatim:title).font(.system(.caption2,design:.rounded,weight:.bold)).frame(width:24,height:22)
                .foregroundStyle(on ? Color.ink:Color.muted)
                .background(on ? color:Color.raised,in:RoundedRectangle(cornerRadius:5,style:.continuous))
                .frame(minWidth:30,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(session.recording || session.armed)
            .accessibilityLabel(label).accessibilityValue(LocalizedStringKey(on ? "On":"Off")).accessibilityIdentifier(id)
    }
    /// 57 · The beat template each drum clip came from, written at its start.
    private var templateLabels:some View {
        ForEach(session.displayProject.tracks[1].clips){clip in
            // 65: a groove of the library shows its feel ("Broken beat").
            if let id=session.displayProject.patterns.first(where:{$0.id==clip.patternID})?.template,let title=BeatPreset.preset(id).map({NSLocalizedString($0.title,comment:"Beat")}) ?? GrooveLibrary.localizedTitle(template:id) {
                laneLabel(title,color:Color.drums,at:clip.start,width:clip.length)
            }
        }
    }
    /// 57 · The bass style of each part, written at the part's start.
    private var bassLabels:some View {
        ForEach(session.displayProject.sections){section in
            if let style=section.backing?.bass {
                laneLabel(NSLocalizedString(style.title,comment:"Bass style"),color:Color.bass,at:section.start,width:section.length)
            }
        }
    }
    private func laneLabel(_ text:String,color:Color,at tick:Int,width ticks:Int)->some View {
        Text(verbatim:text).font(.system(.caption2,weight:.semibold)).lineLimit(1).foregroundStyle(color)
            .padding(.horizontal,5).padding(.vertical,1)
            .background(Color.panel.opacity(0.85),in:RoundedRectangle(cornerRadius:4,style:.continuous))
            .frame(maxWidth:max(24,CGFloat(ticks)/CGFloat(barTicks)*barWidth-8),alignment:.leading)
            .offset(x:CGFloat(tick)/CGFloat(barTicks)*barWidth+4,y:2)
            .opacity(mapMode ? 0:1) // 65: on the map the parts' colours carry the song, not the style names
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    @ViewBuilder private var quickCursorOverlay:some View {
        if let cursor=quickChord,let part=session.displayProject.sections.first(where:{$0.id==cursor.sectionID}) {
            let tick=part.start+cursor.beat*(barTicks/4)
            let width=CGFloat(min(quickBeats*(barTicks/4),part.start+part.length-tick))/CGFloat(barTicks)*barWidth
            RoundedRectangle(cornerRadius:6,style:.continuous).strokeBorder(Color.mint,lineWidth:2)
                .frame(width:max(8,width),height:harmonyHeight-8)
                .offset(x:CGFloat(tick)/CGFloat(barTicks)*barWidth,y:formBandHeight+28+4)
                .allowsHitTesting(false)
        }
    }
    /// 57 · Quick chord entry under the lanes: a length, then the key's chords; the cursor moves on.
    private func chordEntryBar(_ cursor:QuickChordCursor)->some View {
        let diatonic=SongFormBrief.diatonic(keyRoot:session.project.keyRoot,minor:session.project.minor)
        let bar=(session.project.sections.first{$0.id==cursor.sectionID}.map{$0.start/barTicks} ?? 0)+cursor.beat/4+1
        return VStack(spacing:6){
            HStack(spacing:6){
                Text(String(format:NSLocalizedString("Bar %d",comment:"Bar selection"),bar)).font(.system(.caption,design:.monospaced,weight:.semibold)).foregroundStyle(.primary).accessibilityIdentifier("grid.quick.bar")
                ForEach(Array(BackingEditor.quickBeats.enumerated()),id:\.offset){index,beats in quickLengthButton(beats,index:index)}
                Spacer(minLength:0)
                Button{openFullEditor(cursor)}label:{Image(systemName:"slider.horizontal.3").frame(width:44,height:44)}.buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("More chords").accessibilityIdentifier("grid.quick.more")
                Button{withAnimation(Luz.Motion.snap){quickChord=nil}}label:{Text("Done").font(.system(.caption,weight:.semibold)).padding(.horizontal,10).frame(minHeight:44)}
                    .buttonStyle(.plain).foregroundStyle(.primary).accessibilityIdentifier("grid.quick.done")
            }
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:6){ForEach(Array(diatonic.enumerated()),id:\.offset){index,chord in quickChordButton(chord,index:index,cursor:cursor)}}
            }
        }.padding(8).luzGlass(in:RoundedRectangle(cornerRadius:Luz.Radius.surface,style:.continuous))
    }
    private func quickLengthButton(_ beats:Int,index:Int)->some View {
        let on=quickBeats==beats
        let title=beats==2 ? "½":beats==4 ? "1":beats==8 ? "2":"4"
        return Button{quickBeats=beats}label:{
            Text(verbatim:title).font(.system(.caption,design:.rounded,weight:.bold)).frame(width:32,height:32)
                .foregroundStyle(on ? AnyShapeStyle(Color.ink):AnyShapeStyle(.primary)).background(Circle().fill(on ? Color.mint:Color.studioText.opacity(0.10)))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(TabletHover(shape:AnyShape(Circle()))).accessibilityLabel(LocalizedStringKey(beats==2 ? "½ bar":beats==4 ? "1 bar":beats==8 ? "2 bars":"4 bars")).accessibilityIdentifier("grid.quick.length.\(index)")
    }
    private func quickChordButton(_ chord:Chord,index:Int,cursor:QuickChordCursor)->some View {
        Button{writeQuick(chord,at:cursor)}label:{
            VStack(spacing:1){
                Text(verbatim:MusicalNotation.chordSymbol(chord,keyRoot:session.project.keyRoot,minor:session.project.minor,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic)).font(.system(.subheadline,weight:.semibold))
                Text(verbatim:["I","II","III","IV","V","VI","VII"][index]).font(.system(.caption2,design:.serif)).foregroundStyle(.secondary)
            }.frame(minWidth:52,minHeight:44).foregroundStyle(.primary).background(RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).fill(Color.studioText.opacity(0.10)))
        }.buttonStyle(.plain).modifier(TabletHover()).accessibilityIdentifier("grid.quick.chord.\(index)")
    }
    private func writeQuick(_ chord:Chord,at cursor:QuickChordCursor){
        let beats=quickBeats,before=session.project.revision
        var next=cursor.beat
        session.edit{song in next=try BackingEditor.setChord(chord,atBeat:cursor.beat,beats:beats,sectionID:cursor.sectionID,in:&song)}
        guard session.project.revision != before else{return}
        session.previewHold(chord:chord)
        Task{@MainActor in try? await Task.sleep(for:.milliseconds(350));session.endHold()}
        guard let index=session.project.sections.firstIndex(where:{$0.id==cursor.sectionID})else{quickChord=nil;return}
        let part=session.project.sections[index]
        if next*(barTicks/4)<part.length{quickChord=QuickChordCursor(sectionID:part.id,beat:next)}
        else if index+1<session.project.sections.count{quickChord=QuickChordCursor(sectionID:session.project.sections[index+1].id,beat:0)}
        else{withAnimation(Luz.Motion.snap){quickChord=nil};session.showToast(NSLocalizedString("The song's chords are written",comment:"Quick chords"))}
    }
    private func openFullEditor(_ cursor:QuickChordCursor){
        guard let part=session.project.sections.first(where:{$0.id==cursor.sectionID}),let track=session.project.tracks.first(where:{$0.role == .harmony}) else{return}
        let tick=part.start+cursor.beat*(barTicks/4)
        guard let clip=track.clips.first(where:{$0.start<=tick && tick<$0.start+$0.length}),let pattern=session.project.patterns.first(where:{$0.id==clip.patternID})else{return}
        let local=(tick-clip.start+clip.offset)%pattern.length
        quickChord=nil
        selection=ChordSelection(id:UUID(),patternID:pattern.id,tick:local,chord:Chord(root:session.project.keyRoot,quality:session.project.minor ? .minor:.major),duration:min(quickBeats*(barTicks/4),pattern.length-local),timelineTick:tick)
    }
    /// 56 · Muted lanes fade; while something is soloed, the others fade too.
    private func laneOpacity(role:TrackRole)->Double {
        guard let track=session.displayProject.tracks.first(where:{$0.role == role})else{return 1}
        return laneOpacity(id:track.id)
    }
    private func laneOpacity(id:UUID)->Double {
        let tracks=session.displayProject.tracks
        guard let track=tracks.first(where:{$0.id==id})else{return 1}
        if track.mute{return 0.35}
        if MixSolo.any(session.displayProject),!track.solo{return 0.45}
        return 1
    }
    /// 56 · The song's parts as blocks above the bar numbers, each with its calmer/denser glyph.
    private var formBand:some View {
        ZStack(alignment:.topLeading){
            Color.ink
            ForEach(Array(session.displayProject.sections.enumerated()),id:\.element.id){index,section in
                let width=CGFloat(section.length)/CGFloat(barTicks)*barWidth
                // 65: on the map a block is as narrow as its bars (a bar can be 7 pt wide).
                let blockWidth:CGFloat=max(mapMode ? 2:20,width-2),inset:CGFloat=mapMode ? 3:6
                formBlockContent(section,index:index,width:width)
                    .padding(.leading,inset).frame(width:blockWidth,height:formBandHeight-4)
                    .background(SongFormStyle.color(for:section).opacity(session.section.id==section.id ? 0.4:0.2),in:RoundedRectangle(cornerRadius:6,style:.continuous))
                    .contentShape(Rectangle())
                    .onTapGesture{formBlockTapped(section)}
                    .contextMenu{
                        Button("Backing…",systemImage:"square.stack.3d.up"){session.openBacking(section.id)}
                        ForEach(SectionEnergy.allCases){level in Button(LocalizedStringKey(level.title)){setEnergy(level,of:section)}}
                    }
                    .offset(x:CGFloat(section.start)/CGFloat(barTicks)*barWidth+1,y:2)
                    .accessibilityElement(children:.contain).accessibilityIdentifier("grid.form.\(index)")
                    // 65: the map's short names keep the full name for VoiceOver.
                    .modifier(FormBlockName(name:section.name,active:mapMode))
            }
        }.frame(height:formBandHeight)
    }
    /// A part's block: name, texture, energy and transition; 65 · on the map only the name, as far as it fits
    /// (full, three letters, the initial).
    @ViewBuilder private func formBlockContent(_ section:MusicDomain.Section,index:Int,width:CGFloat)->some View {
        HStack(spacing:4){
            if mapMode {
                ViewThatFits(in:.horizontal){
                    Text(verbatim:section.name)
                    Text(verbatim:String(section.name.prefix(3)))
                    Text(verbatim:String(section.name.prefix(1)))
                    Color.clear.frame(width:0,height:0)
                }.font(.system(.caption2,weight:.semibold)).lineLimit(1).foregroundStyle(Color.studioText)
                Spacer(minLength:0)
            }else{
                let energy=section.backing?.resolvedEnergy ?? .normal
                Text(verbatim:section.name).font(.system(.caption2,weight:.semibold)).lineLimit(1).foregroundStyle(Color.studioText)
                if let texture=section.backing?.texture,width>150 {
                    Text(verbatim:"· "+NSLocalizedString(texture.title,comment:"Texture")).font(.system(.caption2)).lineLimit(1).foregroundStyle(Color.muted)
                }
                Spacer(minLength:0)
                Button{cycleEnergy(section)}label:{EnergyGlyph(energy:energy,compact:true).scaleEffect(0.8)}
                    .buttonStyle(.plain).disabled(editingLocked)
                    .accessibilityLabel(LocalizedStringKey(energy.title)).accessibilityIdentifier("grid.energy.\(index)")
                if index+1<session.displayProject.sections.count{transitionMenu(section,index:index)}
            }
        }
    }
    /// 65 · A part on the map zooms into it; the part that holds a loop lets the song play on; otherwise selects.
    private func formBlockTapped(_ section:MusicDomain.Section){
        guard !editingLocked else{return}
        if mapMode {
            // The part opens at the bars' width from before the overview, or as wide as it fits from 68 pt up.
            let width=detailBarWidth ?? CGFloat(TimelineZoom.clampedWidth(Double(timelineWidth)/Double(max(1,section.length/barTicks))))
            Luz.Haptics.selection()
            session.select(section)
            DispatchQueue.main.async{fitPart(width:width)}
            return
        }
        if session.section.id==section.id,session.partLoop != nil{Luz.Haptics.selection();session.releaseLoop();return}
        withAnimation(Luz.Motion.snap){session.select(section)}
    }
    /// 57 · The transition at the end of a part: a glyph, and a menu to pick or remove it.
    private func transitionMenu(_ section:MusicDomain.Section,index:Int)->some View {
        Menu{
            ForEach(["fill-crash","riser","toms","stop","sweep-down","sweep-up"],id:\.self){name in
                Button(LocalizedStringKey(transitionTitle(name))){setTransition(SongActionResolver.transition(name),on:section)}
            }
            if section.transition != nil{Divider();Button("No transition",role:.destructive){setTransition(nil,on:section)}}
        }label:{
            Image(systemName:transitionSymbol(section.transition)).font(.system(.caption,weight:.bold))
                .foregroundStyle(section.transition==nil ? Color.muted:Color.mint)
                .frame(width:30,height:formBandHeight-6).contentShape(Rectangle())
        }.disabled(editingLocked).accessibilityLabel(Text(section.transition.map{$0.localizedSummary} ?? NSLocalizedString("Add a transition",comment:"Transition")))
            .accessibilityIdentifier("grid.transition.\(index)")
    }
    private func transitionTitle(_ name:String)->String {
        switch name{case "fill-crash":"Fill and crash";case "riser":"Riser";case "toms":"Tom fill";case "stop":"Stop";case "sweep-down":"Sweep down";default:"Sweep up"}
    }
    private func transitionSymbol(_ transition:SectionTransition?)->String {
        guard let transition else{return "diamond"}
        if transition.stop != nil{return "pause.fill"}
        if transition.fill == .riser{return "arrow.up.right"}
        if transition.sweep == .down{return "arrow.down.right"}
        if transition.sweep == .up{return "arrow.up.right.circle"}
        return "diamond.fill"
    }
    private func setTransition(_ transition:SectionTransition?,on section:MusicDomain.Section){
        Luz.Haptics.selection()
        let id=section.id
        session.edit{song in if let i=song.sections.firstIndex(where:{$0.id==id}){song.sections[i].transition=transition}}
    }
    private func cycleEnergy(_ section:MusicDomain.Section){
        let next:SectionEnergy=switch section.backing?.resolvedEnergy ?? .normal{case .calm:.normal;case .normal:.dense;case .dense:.calm}
        setEnergy(next,of:section)
    }
    private func setEnergy(_ energy:SectionEnergy,of section:MusicDomain.Section){
        Luz.Haptics.selection()
        let id=section.id
        session.edit{song in try BackingEditor.update([id],in:&song){$0.energy=energy == .normal ? nil:energy}}
        if session.message==nil{session.showToast(NSLocalizedString(energy.title,comment:"Energy"))}
    }
    /// 56 · "Fit part": the selected part fills the width.
    private var fitPartButton:some View {
        Button{fitPart()}label:{Image(systemName:"arrow.left.and.right.square").font(.system(.subheadline)).foregroundStyle(Color.muted).frame(maxWidth:.infinity,maxHeight:.infinity)}
            .buttonStyle(.plain).background(Color.ink).accessibilityLabel("Fit part to screen").accessibilityIdentifier("grid.fit-part")
    }
    /// 65 · `width`: the bar width to open the part at (from the map); nil fits the part whole, narrower than
    /// 68 pt a bar if a long part must. Either way the bars stay where the musician asked (the follow holds).
    private func fitPart(width requested:CGFloat?=nil){
        let part=session.section,bars=max(1,part.length/barTicks)
        guard timelineGeometry.viewportWidth>0 else{return}
        zoomed=true;detailBarWidth=nil
        let available=Double(timelineGeometry.viewportWidth)
        let width=requested ?? CGFloat(TimelineZoom.clampedWidth(available/Double(bars),viewportWidth:available,barCount:timelineBars))
        follow.motion.hold()
        setBarWidthAtOnce(width)
        scrollTimeline(to:min(max(0,CGFloat(timelineBars)*width-CGFloat(available)),CGFloat(part.start)/CGFloat(barTicks)*width),barWidth:width)
    }
    /// 65 · A zoom that scrolls to a place: the width changes at once (an animated width would lay the bars
    /// out narrower frame by frame, and the scroll waits for the last frame), then `scrollTimeline` scrolls.
    private func setBarWidthAtOnce(_ width:CGFloat){
        var transaction=Transaction();transaction.animation=nil
        withTransaction(transaction){barWidth=width}
    }
    /// 65 · Scrolls to `x` at the bar width just set. From the map the content is still the view's width: a
    /// scroll now would stop at 0, and asking again for the same point later does nothing (build-65 CI, the
    /// Bridge stayed at bar 1). So the first request waits in `observeTimeline` until the wider bars are laid
    /// out, as after a pinch.
    private func scrollTimeline(to x:CGFloat,barWidth width:CGFloat){
        let laidOut=abs(timelineGeometry.contentWidth-CGFloat(timelineBars)*width)<1
        if laidOut,abs(timelineGeometry.offset-x)<=0.5{pendingZoom=nil;return}
        pendingZoom=TimelineZoom.Position(barWidth:Double(width),offset:Double(x))
        if laidOut{timelinePosition.scrollTo(x:x)}
    }
    /// 56 · Tap a bar number to pick it; tap another to extend; tap inside the pick to clear.
    private func tapBar(_ bar:Int){
        guard !editingLocked,bar<session.displayProject.length/barTicks else{return}
        Luz.Haptics.selection()
        if let selected=barSelection {
            if selected.contains(bar){barSelection=nil}
            else{barSelection=min(selected.lowerBound,bar)...max(selected.upperBound,bar)}
        }else{barSelection=bar...bar}
    }
    @ViewBuilder private var selectionOverlay:some View {
        if let selected=barSelection {
            Rectangle().fill(Color.mint.opacity(0.14))
                .overlay{Rectangle().strokeBorder(Color.mint.opacity(0.8),lineWidth:1)}
                .frame(width:CGFloat(selected.count)*barWidth,height:musicHeight+28+formBandHeight)
                .offset(x:CGFloat(selected.lowerBound)*barWidth)
                .allowsHitTesting(false)
        }
    }
    /// The part a selection starts in, and the selection's bars inside that part.
    private func selectionPart(_ selected:ClosedRange<Int>)->(section:MusicDomain.Section,bars:Range<Int>)? {
        guard let part=session.project.sections.first(where:{$0.start<=selected.lowerBound*barTicks && selected.lowerBound*barTicks<$0.start+$0.length})else{return nil}
        let first=selected.lowerBound-part.start/barTicks
        let last=min(selected.upperBound-part.start/barTicks,part.length/barTicks-1)
        return (part,first..<(last+1))
    }
    private func selectionActions(_ selected:ClosedRange<Int>)->some View {
        let count=selected.count
        return HStack(spacing:6){
            Text(verbatim:count==1 ? String(format:NSLocalizedString("Bar %d",comment:"Bar selection"),selected.lowerBound+1):String(format:NSLocalizedString("Bars %d–%d",comment:"Bar selection"),selected.lowerBound+1,selected.upperBound+1))
                .font(.system(.caption,design:.monospaced,weight:.semibold)).foregroundStyle(.primary).accessibilityIdentifier("grid.selection")
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:4){
                    // 57: the AI actions come first (Change… · Continue at the end · Variants · Melody), then editing.
                    selectionButton("Change…",symbol:"text.bubble",id:"grid.selection.words"){session.barEditBars=selected;session.presentEditor(.barEdit)}
                    // 66 · The picked bars become the loop (as a drag along the ruler does), and it turns on.
                    selectionButton(TransportText.key("Loop these bars"),symbol:"repeat",id:"grid.selection.loop"){session.setLoopRegion(selected.lowerBound..<selected.upperBound+1);if session.message==nil{barSelection=nil;Luz.Haptics.loopSet()}}
                    if selected.upperBound+1>=session.project.sections.map({($0.start+$0.length)/barTicks}).max() ?? 0 {
                        selectionButton("Continue",symbol:"arrow.right.to.line",id:"grid.selection.continue"){session.presentEditor(.continueIdea)}
                    }
                    selectionButton("Variants",symbol:"square.stack.3d.up",id:"grid.selection.variants"){if let part=selectionPart(selected){session.select(part.section);session.presentEditor(.partVariants)}}
                    selectionButton("Melody",symbol:"music.quarternote.3",id:"grid.selection.melody"){session.openGenerator(.melodyWriter,bars:selected)}
                    selectionButton("Chords",symbol:"pianokeys",id:"grid.selection.chords"){if let part=selectionPart(selected){session.openBacking(part.section.id,page:.chords,bars:part.bars)}}
                    selectionButton("Rhythm",symbol:"metronome",id:"grid.selection.rhythm"){if let part=selectionPart(selected){session.openBacking(part.section.id,page:.rhythm,bars:part.bars)}}
                    Menu{
                        ForEach([2,4,8],id:\.self){times in Button("×"+String(times)){repeatSelection(selected,times:times)}}
                    }label:{Label("Repeat",systemImage:"repeat").font(.system(.caption,weight:.semibold)).foregroundStyle(.primary).padding(.horizontal,10).frame(minHeight:44).background(Color.studioText.opacity(0.10),in:Capsule())}
                        .accessibilityIdentifier("grid.selection.repeat")
                    if let part=selectionPart(selected),part.bars.lowerBound>0 {
                        selectionButton("Split part",symbol:"scissors",id:"grid.selection.split"){splitPart(part.section,atBar:part.bars.lowerBound)}
                    }
                    selectionButton("Export",symbol:"square.and.arrow.up",id:"grid.selection.export"){session.exportBarsPreset=selected;session.exportTake=nil;session.presentEditor(.export)}
                }
            }
            Button{barSelection=nil}label:{Image(systemName:"xmark").font(.caption.weight(.bold)).frame(width:44,height:44)}
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear selection").accessibilityIdentifier("grid.selection.clear")
        }.padding(.leading,10).padding(.vertical,4)
            // 85: the glass lies behind the row, which holds a menu (see `moreMenu`); the row still takes the touches on it.
            .contentShape(RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
            .background{Color.clear.luzGlass(in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous)).allowsHitTesting(false).accessibilityHidden(true)}
    }
    private func selectionButton(_ title:LocalizedStringKey,symbol:String,id:String,action:@escaping()->Void)->some View {
        Button(action:action){Label(title,systemImage:symbol).font(.system(.caption,weight:.semibold)).padding(.horizontal,10).frame(minHeight:44).background(Color.studioText.opacity(0.10),in:Capsule())}
            .buttonStyle(.plain).foregroundStyle(.primary).accessibilityIdentifier(id)
    }
    private func repeatSelection(_ selected:ClosedRange<Int>,times:Int){
        session.edit{try BackingEditor.repeatRange(startBar:selected.lowerBound,bars:selected.count,times:times,in:&$0)}
        if session.message==nil{session.showToast(NSLocalizedString("Repeated",comment:"Bar selection"));Luz.afterMenu{if barSelection==selected{barSelection=nil}}} // 85: the bar holds the menu this came from
    }
    private func splitPart(_ section:MusicDomain.Section,atBar bar:Int){
        let name=section.name+" 2"
        session.edit{try BackingEditor.split(sectionID:section.id,atBar:bar,secondName:name,in:&$0)}
        if session.message==nil{barSelection=nil}
    }
    @ViewBuilder var timeline: some View {
        if clipMode{clipTimeline}else{VStack(spacing:0) { formBand; ruler; harmonyLane.opacity(laneOpacity(role:.harmony)); drumLane.opacity(laneOpacity(role:.drums)); if showsRootBassLane { bassLane.opacity(laneOpacity(role:.bass)) };ForEach(session.displayProject.tracks.filter{$0.role == .melody}){t in melodyLane(t).opacity(laneOpacity(id:t.id))};ForEach(session.displayProject.audioTracks ?? []){t in audioLane(t).opacity(t.mute ? 0.35:1)} }.overlay(alignment:.topLeading){selectionOverlay}.overlay(alignment:.topLeading){quickCursorOverlay}}
    }
    /// 65 · Bar numbers every 1, 2, 4… bars, so a zoomed-out song keeps readable numbers (each bar keeps its
    /// number for taps, VoiceOver and tests; the skipped ones are drawn clear).
    private var rulerLabelStep:Int{[1,2,4,8,16,32].first{CGFloat($0)*barWidth>=22} ?? 64}
    private func rulerColor(bar:Int,step:Int,songBars:Int)->Color{
        if bar%step != 0{return .clear}
        return bar<songBars ? Color.studioText:Color.muted.opacity(0.6)
    }
    var ruler: some View {
        let step=rulerLabelStep,songBars=session.displayProject.length/barTicks
        return HStack(spacing:0) {
            ForEach(0..<timelineBars,id:\.self) { bar in
                Text(String(format:"%02d",bar+1)).font(.system(.caption2, design: .monospaced, weight: .medium))
                    .foregroundStyle(rulerColor(bar:bar,step:step,songBars:songBars)).fixedSize().frame(width:barWidth,alignment:.leading)
                    .overlay(alignment:.bottomLeading){Rectangle().fill(Color.outline).frame(width:1,height:5).offset(y:7)}
                    .frame(height:28).contentShape(Rectangle())
                    // 66: a touch reaches the bar through the loop handle above (`LoopRulerControl`); VoiceOver here (the action makes
                    // the number a button for VoiceOver and for the UI tests).
                    .accessibilityAction{tapBar(bar)}
                    .accessibilityIdentifier("grid.bar.\(bar)")
            }
        }.frame(height:28).background(Color.ink).overlay(alignment:.bottom){Rectangle().fill(Color.outline.opacity(0.7)).frame(height:0.5)}.overlay(alignment:.topLeading){rulerLoop}
        .overlay{
            // 66 · A drag along the bar numbers draws the loop; its edges and middle move it. Taps pick bars.
            LoopRulerControl(barWidth:barWidth,songBars:songBars,region:rulerLoopRegion,editable:loopEditable,
                             tapBar:{bar in tapBar(bar)},
                             draft:{region in loopDraft=region;follow.touching=region != nil},
                             commit:{region in session.setLoopRegion(region);if session.loop{Luz.Haptics.loopSet()}})
        }
    }
    /// 66 · The loop can be drawn now (a take, Perform or a locked edit keeps it as it is).
    private var loopEditable:Bool{!editingLocked && session.audioTakeRange==nil && !clipMode}
    /// 66 · The loop the ruler lets a finger adjust: one on part of the song, or one kept while off.
    private var rulerLoopRegion:Range<Int>?{
        if session.loop,session.partLoop != nil{return session.loopRange.lowerBound/barTicks..<max(session.loopRange.lowerBound/barTicks+1,(session.loopRange.upperBound+barTicks-1)/barTicks)}
        return session.keepsLoopRegion && !session.loop ? session.loopRegionBars:nil
    }
    /// 65 · 66: the loop's bars in the loop's own colour (`Color.loop`). Bright with a band over the numbers while it
    /// holds part of the song or a finger draws it, faint over the whole song, dashed while off but kept for the loop
    /// button. The song playing through with no loop kept draws none.
    @ViewBuilder private var rulerLoop:some View {
        if let draft=loopDraft {
            loopBand(draft.lowerBound*barTicks..<draft.upperBound*barTicks,held:true)
        }else if session.loop || session.audioTakeRange != nil || session.performance.contextActive {
            loopBand(session.loopRange,held:session.partLoop != nil || session.audioTakeRange != nil)
        }else if session.keepsLoopRegion {
            let bars=session.loopRegionBars
            RoundedRectangle(cornerRadius:3,style:.continuous)
                .strokeBorder(Color.loop.opacity(0.6),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                .frame(width:CGFloat(bars.count)*barWidth,height:28)
                .offset(x:CGFloat(bars.lowerBound)*barWidth)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    private func loopBand(_ range:Range<Int>,held:Bool)->some View {
        ZStack(alignment:.top){
            if held{Rectangle().fill(Color.loop.opacity(0.16))}
            Rectangle().fill(Color.loop.opacity(held ? 0.95:0.35)).frame(height:held ? 3:2)
        }
        .frame(width:CGFloat(range.count)/CGFloat(barTicks)*barWidth,height:held ? 28:2,alignment:.top)
        .offset(x:CGFloat(range.lowerBound)/CGFloat(barTicks)*barWidth)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    var harmonyLane: some View {
        ZStack(alignment:.topLeading) {
            gridBackground(height:harmonyHeight)
            if let track=session.displayProject.tracks.first(where:{$0.role == .harmony}) {
                ForEach(track.clips) { clip in
                    if let pattern=session.displayProject.patterns.first(where:{$0.id==clip.patternID}) {
                        ForEach(ClipEditing.chordSlices(clip:clip,pattern:pattern)) { slice in
                            chordCell(clip:clip,pattern:pattern,slice:slice)
                        }
                    }
                }
            }
        }.frame(height:harmonyHeight)
        // 66 · J: rotors to each section's first chord and to empty slots; the dense lane stops growing at AX2.
        .modifier(HarmonyLaneRotors(anchors:AccessibleGridTable.harmonyAnchors(session.displayProject,matrix:speechMatrix),rotor:chordRotor))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChange(of:heldChord){_,id in chordHoldChanged(id)}
    }
    /// 66 · J: the song as VoiceOver reads it, from the lanes' compilation (memoised per song).
    private var speechMatrix:AccessibleGridTable.Matrix{speech.matrix(session.displayProject,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic){compiled.notes(session.displayProject)}}
    private func speechBar(at tick:Int)->AccessibleGridTable.BarInfo?{let bars=speechMatrix.bars,index=tick/barTicks;return bars.indices.contains(index) ? bars[index]:nil}
    /// 65 · The space between chord tiles: 6 pt, 1 pt on the map (where a bar can be 7 pt wide).
    private var chordGap:CGFloat{mapMode ? 1:6}
    func chordCell(clip:Clip,pattern:Pattern,slice:ArrangementChordSlice)->some View {
        let event=slice.event,tick=slice.sourceTick
        let tileWidth:CGFloat=max(mapMode ? 2:8,CGFloat(slice.duration)/CGFloat(barTicks)*barWidth-chordGap)
        return Button {
            if chordHoldEnded { return }
            // 57 · An empty bar opens quick entry: lengths and the key's chords in one row.
            if event==nil,let part=session.project.sections.first(where:{$0.start<=slice.timelineTick && slice.timelineTick<$0.start+$0.length}) {
                Luz.Haptics.selection()
                withAnimation(reduceMotion ? nil:Luz.Motion.snap){quickChord=QuickChordCursor(sectionID:part.id,beat:(slice.timelineTick-part.start)/(barTicks/4))}
                return
            }
            selection=ChordSelection(id:event?.id ?? UUID(),patternID:pattern.id,
                tick:tick,
                chord:event?.chord ?? Chord(root:session.displayProject.keyRoot,quality:session.displayProject.minor ? .minor:.major),
                duration:event?.duration ?? slice.duration,timelineTick:slice.timelineTick)
        } label: { ChordTile(chord:event?.chord,width:tileWidth,height:harmonyHeight-16,keyRoot:session.displayProject.keyRoot,minor:session.displayProject.minor,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic,showDegrees:showDegrees,audio:session.audio,playRange:slice.timelineTick..<(slice.timelineTick+slice.duration),map:mapMode,panNotes:session.displayProject.instrumentPitches) }
        .buttonStyle(StudioQuietButtonStyle()).modifier(TabletHover()).disabled(editingLocked).accessibilityIdentifier("grid.chord.\(slice.id)")
        .modifier(ChordCellAccessibility(session:session,event:event,patternID:pattern.id,slice:slice,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic,
            bar:speechBar(at:slice.timelineTick),locked:editingLocked,rotor:chordRotor))
        .offset(x:CGFloat(slice.timelineTick)/CGFloat(barTicks)*barWidth+chordGap/2,y:8)
        // U29: touch and hold a chord to hear it while the finger stays down (dragging still moves it).
        .simultaneousGesture(LongPressGesture(minimumDuration:0.35).sequenced(before:DragGesture())
            .updating($heldChord) { value, state, _ in if case .second(true,_)=value, let event { state=event.id } }
            .onEnded { value in
            if case .second(true,let drag?)=value,let event {
                let delta=Int((drag.translation.width/barWidth*16).rounded())*240
                session.edit { p in
                    guard let i=p.patterns.firstIndex(where:{$0.id==clip.patternID}),let n=p.patterns[i].chords.firstIndex(where:{$0.id==event.id})else{return}
                    p.patterns[i].chords[n].tick=max(0,min(p.patterns[i].length-event.duration,event.tick+delta))
                }
            }
        })
        // U29: touch and hold is for listening; "Change by voice" and "Delete chord" are in the
        // chord editor's ⋯ menu, one tap away.
    }
    /// U29 · Starts and stops the held chord's sound; the release that ends a hold opens nothing.
    private func chordHoldChanged(_ id:UUID?) {
        if let id {
            chordHoldEnded=true
            if let chord=session.displayProject.patterns.lazy.flatMap(\.chords).first(where:{$0.id==id})?.chord { session.previewHold(chord:chord) }
        } else {
            session.endHold()
            Task { @MainActor in try? await Task.sleep(for:.milliseconds(400)); chordHoldEnded=false }
        }
    }
    var drumLane: some View {
        ZStack(alignment:.topLeading) {
            gridBackground(height:drumHeight)
            Canvas { context,_ in
                for note in compiled.notes(session.displayProject) where note.pad>=0 {
                    let x=CGFloat(note.tick)/CGFloat(barTicks)*barWidth
                    let y=CGFloat(note.pad%4)*max(10,(drumHeight-28)/4)+16
                    context.fill(Path(roundedRect:CGRect(x:x+2,y:y,width:max(3,barWidth/32),height:5),cornerRadius:1),with:.color(.drums.opacity(note.pad==2 ? 0.4:0.9)))
                }
            }.accessibilityLabel("Drum pattern. Edit in Jam.")
            templateLabels
        }.frame(height:drumHeight).onTapGesture{session.tab=1}
    }
    var bassLane: some View {
        ZStack(alignment:.topLeading) {
            gridBackground(height:bassHeight)
            if let index=session.displayProject.tracks.firstIndex(where:{$0.role == .bass}) {
                Canvas { context,_ in
                    for note in compiled.notes(session.displayProject) where note.track==index {
                        let x=CGFloat(note.tick)/CGFloat(barTicks)*barWidth
                        let width=CGFloat(note.duration)/CGFloat(barTicks)*barWidth
                        let top=min(28,bassHeight*0.3)
                        context.fill(Path(roundedRect:CGRect(x:x+4,y:top,width:max(3,width-8),height:min(24,bassHeight-top-4)),cornerRadius:4),with:.color(.bass.opacity(0.18)))
                        context.fill(Path(roundedRect:CGRect(x:x+12,y:top+10,width:max(3,width-24),height:3),cornerRadius:1),with:.color(.bass.opacity(0.7)))
                    }
                }
            } else {
                Button("+ Add root bass"){session.presentEditor(.bass)}.font(.system(.caption)).foregroundStyle(Color.bass).padding(20)
            }
            bassLabels
        }.frame(height:bassHeight).onTapGesture{session.presentEditor(.bass)}
    }
    func melodyLane(_ track:Track)->some View {
        ZStack(alignment:.topLeading){gridBackground(height:melodyHeight)
            Canvas{context,_ in
                if let index=session.displayProject.tracks.firstIndex(where:{$0.id==track.id}){
                    for n in compiled.notes(session.displayProject) where n.track==index{let x=CGFloat(n.tick)/CGFloat(barTicks)*barWidth;let y=CGFloat(84-min(84,max(48,n.pitch)))/36*48+10;context.fill(Path(roundedRect:CGRect(x:x+2,y:y,width:max(3,CGFloat(n.duration)/CGFloat(barTicks)*barWidth-2),height:5),cornerRadius:2),with:.color(.mint.opacity(0.7)))}
                }
            }
        }.frame(height:melodyHeight).contentShape(Rectangle()).onTapGesture{session.openNotes(track.id)}.accessibilityLabel("Edit \(track.displayName)")
    }
    /// 54 · A recorded audio track: its takes as blocks where they play; tap to record or edit.
    func audioLane(_ track:AudioTrack)->some View {
        ZStack(alignment:.topLeading){gridBackground(height:melodyHeight)
            Canvas{context,_ in
                let bpm=session.displayProject.bpm
                for clip in track.clips{
                    let x=CGFloat(clip.start)/CGFloat(barTicks)*barWidth,width=max(4,CGFloat(clip.end(bpm:bpm)-clip.start)/CGFloat(barTicks)*barWidth)
                    let rect=CGRect(x:x+1,y:10,width:width-2,height:melodyHeight-20)
                    context.fill(Path(roundedRect:rect,cornerRadius:6),with:.color(StemLane.color(track).opacity(AudioTrackEditing.audible(track,in:session.displayProject) ? 0.35:0.15)))
                    context.stroke(Path(roundedRect:rect,cornerRadius:6),with:.color(StemLane.color(track).opacity(0.8)),lineWidth:1)
                }
            }
        }.frame(height:melodyHeight).contentShape(Rectangle()).onTapGesture{session.presentEditor(StemLane.sheet(track))}
            .accessibilityElement().accessibilityLabel(Text(verbatim:track.name)).accessibilityValue(Text(String(format:NSLocalizedString("%d takes",comment:"Audio lane"),track.clips.count)))
            .accessibilityAddTraits(.isButton).accessibilityIdentifier("grid.audio.\(track.id.uuidString)")
    }
    private func audioTrackLabel(_ track:AudioTrack,lane:Int)->some View {
        VStack(alignment:.leading,spacing:2){
            Button{session.presentEditor(StemLane.sheet(track))}label:{
                HStack(spacing:4){
                    Image(systemName:StemLane.symbol(track)).font(.system(.caption,weight:.medium)).foregroundStyle(StemLane.color(track))
                    Text(verbatim:track.name).font(.system(.caption2,weight:.semibold)).lineLimit(1).foregroundStyle(Color.studioText)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("grid.audio-track.\(lane)")
            HStack(spacing:4){
                switchButton("M",on:track.mute,color:Color.record,label:"Mute",id:"grid.audio-mute.\(lane)"){session.mixerImmediate{p in if p.audioTracks?.indices.contains(lane)==true{p.audioTracks?[lane].mute.toggle()}}}
                switchButton("S",on:track.solo,color:Color.mint,label:"Solo",id:"grid.audio-solo.\(lane)"){session.mixerImmediate{p in if p.audioTracks?.indices.contains(lane)==true{p.audioTracks?[lane].solo.toggle()}}}
            }
        }.padding(.leading,6).padding(.trailing,10).frame(width:gutter,height:melodyHeight,alignment:.leading)
            .background(Color.ink)
            .overlay(alignment:.trailing){TrackLevelBar(audio:session.audio,meter:.recording(lane),color:StemLane.color(track)).padding(.vertical,12)}
            .overlay(alignment:.bottom){Rectangle().fill(Color.outline.opacity(0.4)).frame(height:0.5)}
    }
    func gridBackground(height: CGFloat)->some View {
        Canvas{context,size in
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.panel))
            // 65: zoomed out to a map, beats and then the bar stripes would turn to noise; bars stay.
            for bar in 0..<timelineBars where bar%2==1 && barWidth>=16 {
                let rect=CGRect(x:CGFloat(bar)*barWidth,y:0,width:barWidth,height:height)
                context.fill(Path(rect),with:.color(.raised.opacity(0.22)))
            }
            for step in stride(from:0,through:timelineBars*4,by:barWidth>=32 ? 1:4) {
                let x=CGFloat(step)*barWidth/4
                var line=Path();line.move(to:CGPoint(x:x,y:0));line.addLine(to:CGPoint(x:x,y:height))
                let major=step%4==0
                context.stroke(line,with:.color(Color.outline.opacity(major ? 0.65:0.2)),lineWidth:major ? 0.75:0.5)
            }
            // 56 · Where each part starts, in the part's colour, through every lane.
            for section in session.displayProject.sections where section.start>0 {
                let x=CGFloat(section.start)/CGFloat(barTicks)*barWidth
                var line=Path();line.move(to:CGPoint(x:x,y:0));line.addLine(to:CGPoint(x:x,y:height))
                context.stroke(line,with:.color(SongFormStyle.color(for:section).opacity(0.9)),lineWidth:1.5)
            }
            var bottom=Path();bottom.move(to:CGPoint(x:0,y:height));bottom.addLine(to:CGPoint(x:size.width,y:height))
            context.stroke(bottom,with:.color(.outline.opacity(0.65)),lineWidth:0.75)
        }
    }
}

/// What floats over the bars: the panels in the scroll view's bottom bar and, over the bars that end there, «К плейхеду».
/// 84: hung on the panels with an alignment guide, iOS 26 laid it on them: while it showed, Claude and More could not be pressed.
private struct GridFloats<Panels:View,Catching:View>:ViewModifier {
    let panels:Panels
    let catching:Catching
    func body(content:Content)->some View {
        content.overlay(alignment:.bottom){catching}.safeAreaBar(edge:.bottom,spacing:0){panels}
    }
}

/// 65 · On the map a part's block shows a short name; VoiceOver still reads the whole one.
private struct FormBlockName:ViewModifier {
    let name:String
    let active:Bool
    @ViewBuilder func body(content:Content)->some View {
        if active{content.accessibilityLabel(Text(verbatim:name))}else{content}
    }
}

/// Keep the drag source and receiver on the same native Transferable contract.
/// Locked clips retain tap/launch behavior without exporting an empty provider.
struct ArrangementDragSource:ViewModifier {
    let payload:String?
    @ViewBuilder func body(content:Content)->some View {
        if let payload{content.draggable(payload)}else{content}
    }
}

struct ChordTile: View {
    let chord: Chord?
    let width: CGFloat
    let height:CGFloat
    let keyRoot:Int
    let minor:Bool
    let spelling:PitchSpelling
    let showDegrees:Bool
    /// Luz: the chord under the playhead lights up in amber (read in a tiny view).
    var audio:AudioController?=nil
    var playRange:Range<Int>?=nil
    /// 65 · The Grid is zoomed out to a map of the song: a narrow chord becomes a block.
    var map=false
    /// 76 · The song's handpan (ding first): the tile reads the chord as the pan's field numbers ("D 1 4 6 8") in place of the note bars.
    var panNotes:[Int]?=nil
    @AppStorage("handpan.numbers") private var panNumbers=true
    @Environment(\.colorSchemeContrast) private var contrast
    private var inset:CGFloat{width<64 ? 8:12}
    private var panTab:String?{
        guard panNumbers,let panNotes,let chord else{return nil}
        let line=HandpanTab.line(ChordTones.highlight(chord),notes:panNotes)
        return line.isEmpty ? nil:line
    }
    private var symbol:String{chord.map{MusicalNotation.chordSymbol($0,keyRoot:keyRoot,minor:minor,spelling:spelling)} ?? "+"}
    var body: some View {
        // 65: zoomed out to the whole song a chord is a block in the harmony colour; VoiceOver still reads it.
        if map,width<24 {
            RoundedRectangle(cornerRadius:2,style:.continuous).fill(Color.harmony.opacity(chord == nil ? 0.08:0.35))
                .overlay{if let audio,let playRange{PlayingHighlight(audio:audio,range:playRange,color:.harmony)}}
                .frame(width:width,height:height)
                .accessibilityElement().accessibilityLabel(Text(verbatim:symbol))
        } else { tile }
    }
    private var tile: some View {
        VStack(alignment:.leading,spacing:showDegrees ? 6:13) {
            HStack {
                Text(symbol).font(.system(size:25,weight:.semibold)).tracking(-0.6)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(chord == nil ? Color.harmony:Color.studioText)
                Spacer(minLength:0)
            }
            if let chord {
                if showDegrees{Text(MusicalNotation.degreeSymbol(chord,keyRoot:keyRoot,minor:minor)).font(.caption.weight(.medium)).foregroundStyle(Color.harmony).lineLimit(1).accessibilityIdentifier("grid.chord-degree")}
                if let panTab,width>=40 {
                    Text(verbatim:panTab).font(.system(size:12,weight:.semibold,design:.monospaced)).foregroundStyle(Color.studioText.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.5).accessibilityIdentifier("grid.chord-tab")
                } else {
                let notes: [Int] = chord.notes
                let spacing: CGFloat = width < 64 ? 1 : 3
                let gapCount: Int = max(0, notes.count - 1)
                let gapsWidth: CGFloat = CGFloat(gapCount) * spacing
                let availableWidth: CGFloat = width - inset*2 - gapsWidth
                let noteCount: CGFloat = CGFloat(max(1, notes.count))
                let noteWidth: CGFloat = max(2, availableWidth / noteCount)
                HStack(spacing: spacing) {
                    ForEach(Array(notes.enumerated()),id:\.offset) { _,note in
                        let noteOffset: CGFloat = CGFloat(72 - note) / 4
                        RoundedRectangle(cornerRadius:1,style:.continuous).fill(Color.harmony.opacity(0.75))
                            .frame(width: noteWidth, height: 3)
                            .offset(y: noteOffset)
                    }
                }
                }
                if !showDegrees || height>=112{Text(chord.customIntervals == nil ? chord.quality.label:NSLocalizedString("Custom chord",comment:"Chord formula label"))
                    .font(.system(.caption2, weight: .medium)).lineLimit(1).foregroundStyle(Color.harmony)
                }
            }
        }.padding(inset).frame(width:width,height:height,alignment:.topLeading)
            .background{
                RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).fill(Color.panel)
                    .overlay{
                        RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).fill(
                            LinearGradient(colors:[Color.harmony.opacity(chord == nil ? 0.03:0.13),Color.harmony.opacity(chord == nil ? 0.01:0.04)],startPoint:.topLeading,endPoint:.bottomTrailing)
                        )
                    }
            }
            .overlay(alignment:.topLeading){
                RoundedRectangle(cornerRadius:1,style:.continuous).fill(Color.harmony.opacity(chord == nil ? 0.25:0.8))
                    .frame(width:max(0,min(24,width-inset*2)),height:2).padding(.leading,inset).padding(.top,0.5)
            }
            .overlay{RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous).strokeBorder(Color.harmony.opacity(chord == nil ? 0.2:0.4),lineWidth:0.75)}
            .overlay{if let audio,let playRange{PlayingHighlight(audio:audio,range:playRange,color:.harmony)}}
            .clipShape(RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
    }
}

/// U45 · One quiet suggestion for the next step; "Not now" hides it for this song.
/// 54 · Right after "Track in a minute": play it, post a 15-second clip, or get another one.
struct QuickTrackCard: View {
    @Bindable var session: Session
    @State private var working = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Your track is ready", systemImage: "sparkles").font(.headline)
            Text("Play it, post a short clip, or try another beat and melody. Every part stays editable.")
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    session.exportPreset = Session.ExportFormat.video.rawValue
                    session.exportClip = .short
                    session.sheet = .export
                } label: { Label("Share 15 s", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle()).disabled(working).accessibilityIdentifier("quick.share")
                Button {
                    working = true
                    Task { await session.anotherQuickTrack(); working = false }
                } label: { Label("Another one", systemImage: "dice").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).disabled(working).accessibilityIdentifier("quick.another")
            }
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quick.card")
    }
}

struct NextStepCard: View {
    @Bindable var session: Session
    @AppStorage("nextStep.hidden") private var hiddenRaw = ""
    @AppStorage("nextStep.off") private var off = false
    var body: some View {
        let key = session.project.id.uuidString
        // UI tests check other screens; the hint shows there only when asked for.
        let allowed = !Luz.uiTesting || ProcessInfo.processInfo.arguments.contains("--next-step")
        if allowed, !off, !session.performance.contextActive, !session.recording, !hiddenRaw.contains(key), let step = NextStepAdvisor.suggest(session.project) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb").foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(LocalizedStringKey(step.message)).font(.caption).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { session.run(step.command) } label: { Text("Go").font(.caption.weight(.semibold)).padding(.horizontal, 10).frame(minHeight: 44) }
                    .buttonStyle(StudioActionStyle(color: .mint, prominent: true)).fixedSize().accessibilityIdentifier("next-step.go")
                Menu {
                    Button("Not now") { hiddenRaw = String((hiddenRaw + "," + key).suffix(4000)) }
                    Button("Stop suggesting") { off = true }
                } label: { Image(systemName: "xmark").font(.caption).foregroundStyle(Color.muted).frame(width: 44, height: 44) }
                    .accessibilityLabel("Hide the suggestion")
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .accessibilityElement(children: .contain).accessibilityIdentifier("next-step")
        }
    }
}

/// 84 · «…» on the Grid (and "Studio tools" at the large type sizes): a view of its own that is built again only when its rows change. The
/// Grid is drawn again while its bars follow the playhead and while the music changes; a menu that is open must not be rebuilt with it.
struct GridToolsMenu: View, Equatable {
    let session: Session
    /// The lanes show the root bass; without its lane the menu adds one.
    let rootBass: Bool
    /// "Studio tools" as words, for the accessibility type sizes.
    let large: Bool

    nonisolated static func == (a: Self, b: Self) -> Bool { a.session === b.session && a.rootBass == b.rootBass && a.large == b.large }

    var body: some View {
        if large { largeMenu } else { compactMenu }
    }

    /// 57 · Create · Understand · Learn: the AI and learning tools, the same in the compact and the large-type menu.
    @ViewBuilder private var aiToolMenus: some View {
        Menu("Create", systemImage: "sparkles") {
            // 59: Claude first: a whole track from words.
            Button("Compose a track with Claude", systemImage: "sparkles") { session.openComposer() }.accessibilityIdentifier("tools.claude-compose")
            Button("Write in the scale", systemImage: "music.quarternote.3") { session.openGenerator(.melodyWriter) }.accessibilityIdentifier("tools.melody")
            Button("Backing under my phrase", systemImage: "waveform.and.mic") { session.openGenerator(.phraseBacking) }.accessibilityIdentifier("tools.phrase")
            Button("New versions of this part", systemImage: "square.stack.3d.up") { session.presentEditor(.partVariants) }.accessibilityIdentifier("tools.variants")
            Button("Continue the idea", systemImage: "arrow.right.to.line") { session.presentEditor(.continueIdea) }.accessibilityIdentifier("tools.continue")
            Button("Chords from a song or photo", systemImage: "camera.viewfinder") { session.presentEditor(.chordImport) }.accessibilityIdentifier("tools.chord-photo")
            Button("Song form from lyrics", systemImage: "text.append") { session.presentEditor(.lyricsForm) }.accessibilityIdentifier("tools.lyrics-form")
        }.accessibilityIdentifier("tools.create")
        Menu("Understand", systemImage: "text.book.closed") {
            Button("Explain my song", systemImage: "text.book.closed") { session.presentEditor(.explainSong) }.accessibilityIdentifier("tools.explain")
            Button("Arrangement doctor", systemImage: "stethoscope") { session.presentEditor(.doctor) }.accessibilityIdentifier("tools.doctor")
            Button("Mix in words", systemImage: "text.bubble") { session.presentEditor(.mixWords) }.accessibilityIdentifier("tools.mix-words")
        }.accessibilityIdentifier("tools.understand")
        Menu("Learn", systemImage: "graduationcap") {
            Button("Rhythm trainer", systemImage: "metronome") { session.presentEditor(.rhythmTrainer) }.accessibilityIdentifier("tools.trainer")
            Button("Harmony teacher", systemImage: "person.fill.questionmark") { session.presentEditor(.teacher) }.accessibilityIdentifier("tools.teacher")
            // 54: lessons with exercises checked on your song, and assignments for students.
            Button("Harmony course", systemImage: "book.closed") { session.presentEditor(.course) }.accessibilityIdentifier("course.open")
        }.accessibilityIdentifier("tools.learn")
    }

    private var largeMenu: some View {
        Menu{
            Button("New track from a description") { session.openTrackBuilder() }
            Button("Backing") { session.openBacking() }
            if !rootBass {
                Button("+ Add root bass") { session.presentEditor(.bass) }.accessibilityIdentifier("bass.open")
            }
            Button("Harmony lab"){session.presentEditor(.harmony)};Button("Piano roll"){session.openNotes()};Button("Claude: compose in words",systemImage:"sparkles"){session.presentEditor(.assistant)}.accessibilityIdentifier("assistant.open");Button("Voice to MIDI"){session.presentEditor(.voice)};Button("Perform"){session.sheet = .perform};Button(BackingCopy.text("Play over a backing track")){session.finishTake();session.sheet = .backingMode};Button(TapeCopy.text("Tape loop"),systemImage:"recordingtape"){session.openTapeLooper()}.accessibilityIdentifier("tape.open.menu");Button("MIDI devices"){session.presentEditor(.midiDevices)}
            // 57: the same AI tools as the compact menu, so large type misses none of them.
            Button("Restyle"){session.presentEditor(.restyle)}.accessibilityIdentifier("tools.restyle")
            Button("Add transitions"){session.run(.transitions)}.accessibilityIdentifier("tools.transitions")
            Button("Scale or handpan"){session.presentEditor(.scalePicker)}.accessibilityIdentifier("tools.scale")
            aiToolMenus
            Button("Band sheet"){session.presentEditor(.bandSheet)}
            Button(LoopsText.string("Loops…")){session.presentEditor(.loops)}.accessibilityIdentifier("tools.loops")
            Divider()
            Button("Settings",systemImage:"gearshape"){session.presentEditor(.settings)}.accessibilityIdentifier("settings.open")
        }label:{Text("Studio tools").frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())} // 85: the whole panel opens it
    }

    private var compactMenu: some View {
        Menu{
            // 60: a whole song from a description (always a new project).
            Button(WS.t("Whole song…"), systemImage:"sparkles") { session.openWholeSong() }.accessibilityIdentifier("tools.whole-song")
            Button("New track from a description", systemImage:"music.note.list") { session.openTrackBuilder() }
            // 57: the same chords in another style; transitions between every part; the song's scale.
            Button("Restyle", systemImage:"paintpalette") { session.presentEditor(.restyle) }.accessibilityIdentifier("tools.restyle")
            Button("Add transitions", systemImage:"diamond.fill") { session.run(.transitions) }.accessibilityIdentifier("tools.transitions")
            Button("Scale or handpan", systemImage:"circle.hexagongrid") { session.presentEditor(.scalePicker) }.accessibilityIdentifier("tools.scale")
            // 57: generators (on this iPhone, finer with Claude), understanding and learning.
            aiToolMenus
            Button("Band sheet", systemImage:"doc.richtext") { session.presentEditor(.bandSheet) }.accessibilityIdentifier("tools.bandsheet")
            // 60: note loops that move to the song's key and tempo (group R).
            Button(LoopsText.string("Loops…"), systemImage:"square.stack.3d.down.right") { session.presentEditor(.loops) }.accessibilityIdentifier("tools.loops")
            if !rootBass {
                Button("+ Add root bass", systemImage:"waveform") { session.presentEditor(.bass) }.accessibilityIdentifier("bass.open")
            }
            Button("Voice",systemImage:"waveform.badge.mic"){session.presentEditor(.voice)}.accessibilityIdentifier("voice.open")
            // 54: record a voice or an instrument as audio over the song.
            Button("Record audio",systemImage:"mic.circle"){session.presentEditor(.audioTracks)}.accessibilityIdentifier("audio.open")
            // 61 · T: a song file becomes a new song made of its stems.
            Button{session.presentEditor(.stems)}label:{Label{Text(verbatim:StemsCopy.text("Song to stems…"))}icon:{Image(systemName:"waveform.badge.plus")}}.accessibilityIdentifier("grid.stems")
            Button("Perform",systemImage:"waveform.path"){session.finishTake();session.sheet = .perform}.accessibilityIdentifier("perform.open")
            // 69 · Backing mode: play live over the song (minus-one, click, setlist).
            Button{session.finishTake();session.sheet = .backingMode}label:{Label{Text(verbatim:BackingCopy.text("Play over a backing track"))}icon:{Image(systemName:"music.note.list")}}.accessibilityIdentifier("backing.open")
            Button{session.openTapeLooper()}label:{Label{Text(verbatim:TapeCopy.text("Tape loop"))}icon:{Image(systemName:"recordingtape")}}.accessibilityIdentifier("tape.open")
            Button("MIDI devices",systemImage:"pianokeys"){session.presentEditor(.midiDevices)}.accessibilityIdentifier("midi.open")
            Divider()
            Button("Settings",systemImage:"gearshape"){session.presentEditor(.settings)}.accessibilityIdentifier("settings.open")
        }label:{Image(systemName:"ellipsis").frame(width:44,height:44)}.accessibilityLabel("More studio tools").accessibilityIdentifier("tools.more")
    }
}

/// U37 · A thin level meter at the edge of a track header: the track colour fills from the bottom
/// with the kernel's level; at rest it is the faint track line.
/// 84: it reads the engine here and not in the Grid, which holds the tools' menu.
struct TrackLevelBar: View {
    let audio: AudioController
    /// Nil for a track without a bus of its own.
    let meter: EngineMeter?
    let color: Color
    var body: some View {
        let level = meter?.level(audio) ?? 0
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                Rectangle().fill(color.opacity(0.35))
                Rectangle().fill(color).frame(height: geometry.size.height * CGFloat(min(1, max(0, level.squareRoot()))))
            }
        }
        .frame(width: 3)
        .accessibilityElement()
        .accessibilityLabel(Text("Level"))
        .accessibilityValue(Text(level > 0.01 ? "Playing" : "Silent"))
        .accessibilityIdentifier("grid.level")
    }
}

// U15 · The song table for VoiceOver (`GridAccessibleTable`) moved to Build66Access.swift in 66.

/// 56 · The lanes draw from one compilation per musical change instead of one per lane.
@MainActor final class GridCompiledNotes {
    private var cache=MusicCompilationCache()
    func notes(_ project:Project)->[CompiledNote]{cache.notes(project)}
}
