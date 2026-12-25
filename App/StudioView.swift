import SwiftUI
import UIKit
import MusicDomain
struct StudioView: View {
    @Bindable var session: Session
    @AppStorage("studio.visualMetronome") private var visualMetronome=false
    @AppStorage("studio.recordLock") private var recordLock=false
    /// U14 · One-hand reach: the top buttons move into the bottom panel.
    @AppStorage("studio.oneHand") private var oneHand=false
    @AppStorage("studio.pitchSpelling") private var spellingValue=PitchSpelling.automatic.rawValue
    @Namespace private var tabPuck
    /// Sheets grow out of the control that opened them (Luz zoom transitions).
    @Namespace private var sheetZoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var saveCard=false
    @State private var prewarm=false
    private var displayedKeyName:String{
        let project=session.displayProject
        let root=MusicalNotation.pitchClassName(project.keyRoot,keyRoot:project.keyRoot,minor:project.minor,spelling:PitchSpelling(rawValue:spellingValue) ?? .automatic)
        // 57: a song in a scale or handpan tuning shows it ("D Kurd").
        if let scale=project.scale,let kind=ScaleCatalog.kind(scale.kind){return root+" "+NSLocalizedString(kind.name,comment:"Scale")}
        if let scale=project.scale,scale.kind=="custom"{return root+" "+(scale.name.flatMap{$0.isEmpty ? nil:$0} ?? NSLocalizedString("My pan",comment:"Scale"))}
        return root+" "+NSLocalizedString(project.minor ? "minor":"major",comment:"Key mode")
    }
    @Environment(\.verticalSizeClass) private var verticalSize
    /// U39: compact, normal or large bars and tabs.
    @Environment(\.studioDensity) private var density
    private var landscape:Bool{verticalSize == .compact}
    /// U42: with the recording lock on, only the instrument and Stop respond while recording.
    private var recordLocked:Bool{recordLock && session.recording}
    /// 58-LG: Jam's chrome is solid (real-time rule). Only the bars read it, so sheets opened
    /// from Jam keep their glass.
    private var solidChrome:Bool{session.tab == 1}
    // U64 · 58-LG: one workspace with floating bars that change on rotation, so the workspace (its
    // selection, scroll, zoom and open sheets) is the same view in portrait and landscape. The
    // content scrolls under the bars; each bar has its own GlassEffectContainer (one container for the
    // whole screen tripped SwiftUI's SDF layer in the build-58 UI run). 84: and a bar's container holds only glass
    // that is always there. The console's crashed there again as a sheet closed; a row had just joined it, the likely cause. What comes and
    // goes (that row, the loop chip, the room strip) stands outside with glass of its own.
    private var studioLayout: some View {
        workspaceStage
            .safeAreaBar(edge:.top,spacing:0){topBar}
            .safeAreaBar(edge:.bottom,spacing:0){bottomBar}
            .safeAreaBar(edge:.trailing,spacing:0){trailingBar}
    }
    /// 84 · The header's height. A toast hangs under it: it stays long enough to be read, and over the header it hid Undo,
    /// which is what most of its texts are about.
    @State private var headerHeight:CGFloat=0
    private var topBar: some View {
        VStack(spacing:6){
            GlassEffectContainer(spacing:LuzGlass.spacing){
                if landscape{compactHeader}
                else{header.disabled(recordLocked).opacity(recordLocked ? 0.45:1)}
            }
            tourCard
            RoomStrip(session:session)   // 61 · J: the room strip under the header (empty without a room)
        }.modifier(StudioChrome(solid:solidChrome,edge:.top))
        .onGeometryChange(for:CGFloat.self){$0.size.height}action:{headerHeight=$0}
    }
    @ViewBuilder private var bottomBar: some View {
        if !landscape{dock.modifier(StudioChrome(solid:solidChrome,edge:.bottom))}
        // 65: in landscape the loop chip floats at the bottom (the sidebar column has no height to spare). 84: with the song's slider and
        // volume over the Grid, as in portrait.
        else if session.partLoop != nil || session.tab==0{HStack(spacing:LuzGlass.gap){
                if session.partLoop != nil{TransportLoopChip(session:session).frame(maxWidth:420)}
                if session.tab==0{TransportScrubber(session:session)}
            }
            .padding(.horizontal,8).padding(.bottom,4).modifier(StudioChrome(solid:solidChrome,edge:.bottom))}
    }
    @ViewBuilder private var trailingBar: some View {
        if landscape{GlassEffectContainer(spacing:LuzGlass.spacing){compactSidebar}.modifier(StudioChrome(solid:solidChrome,edge:.trailing))}
    }
    /// Audio and save errors and the I68 recovery offer, above the studio.
    @ViewBuilder private var notices: some View {
        if let error=session.audio.error {LuzNotice(kind:.danger,symbol:"speaker.slash",text:LocalizedStringKey(error),actions:[("Retry",{_ = session.ensureAudio()})]).padding(.horizontal,8).padding(.top,6).transition(Luz.Transition.drop(reduceMotion))}
        // I68: the app stopped before saving the last edits; bring them back or let them go.
        if let journal=session.recoverable {
            LuzNotice(kind:.caution,symbol:"clock.arrow.circlepath",
                      text:LocalizedStringKey(String(format:NSLocalizedString("Restore unsaved changes? %@",comment:"Recovery"),HistoryText.line(journal.changes(over:session.project)))),
                      actions:[("Restore",{session.restoreRecoverable()}),("Discard",{session.discardRecoverable()})])
                .padding(.horizontal,8).padding(.top,6).accessibilityIdentifier("studio.recovery").transition(Luz.Transition.drop(reduceMotion))
        }
        if let error=session.saveError {LuzNotice(kind:.danger,text:LocalizedStringKey(error),actions:[("Retry",{Task{await session.save()}}),("Save copy",{Task{await session.saveCopy()}})]).padding(.horizontal,8).padding(.top,6).transition(Luz.Transition.drop(reduceMotion))}
        // 59: instruments getting ready, light versions, instruments not installed here (group D).
        LibraryNotices(session:session)
        HandsFreeNotices(session:session).padding(.horizontal,8) // 60 · G: hands-free intro and "headphones only", once a session
        // 61: a minimized separation (T), plug-ins missing, crashed or overloaded (U), the room offline or waiting (J);
        // each is empty until its group fills it.
        StemsProgressNotice(session:session)
        PluginNotices(session:session)
        RoomNotices(session:session)
    }
    /// The studio with its notices, companions and toast (split from `body` for the type checker).
    /// Each floating bar holds its own GlassEffectContainer (see `topBar`, `bottomBar`, `trailingBar`).
    private var stage: some View {
        VStack(spacing:0){
            notices
            studioLayout.overlay(alignment:.top){toast}
                .overlay(alignment:.top){RoomHint(session:session,solid:solidChrome).padding(.top,headerHeight+8)}
        }
        .animation(reduceMotion ? nil:Luz.Motion.morph,value:session.saveError).animation(reduceMotion ? nil:Luz.Motion.morph,value:session.audio.error)
        .background(Color.ink).foregroundStyle(Color.studioText)
        .overlay{if AudioRuntimeQA.enabled{AudioRuntimeQAView(session:session)}}
        // U20: UI tests read the launch time from here.
        .overlay(alignment:.topLeading){if Luz.uiTesting{Text(verbatim:"\(session.launchMilliseconds)").font(.caption2).foregroundStyle(Color.clear).frame(width:2,height:2).clipped().allowsHitTesting(false).accessibilityIdentifier("studio.launch-ms")
            Text(verbatim:"\(session.holdPreviews) \(session.holdSounding ? "on":"off")").font(.caption2).foregroundStyle(Color.clear).frame(width:2,height:2).clipped().allowsHitTesting(false).accessibilityIdentifier("studio.hold")}}
        .background{UndoGestureInstaller(undo:{session.gestureUndo(false)},redo:{session.gestureUndo(true)},systemUndo:{session.attachSystemUndo($0)}).frame(width:0,height:0).accessibilityHidden(true)}
        // 61 · I: on iPad the menu bar has these commands (TabletCommands); the hidden buttons stay on every iPhone.
        .background{if !TabletDevice.isPad{StudioKeyCommands(session:session)}}
        .overlay(alignment:.top){if visualMetronome && session.audio.playing{VisualMetronome(session:session).allowsHitTesting(false)}}
        .background{BarAnnouncer(audio:session.audio)}
        .overlay(alignment:.bottom){ComfortCompanions(session:session)}
        .animation(toastMotion,value:session.toast)
    }
    /// The toast arrives and leaves as a drop of glass; Reduce Motion keeps a short cross-fade.
    private var toastMotion:Animation{
        if reduceMotion{return .easeOut(duration:0.15)}
        return session.toast == nil ? Luz.Motion.glassOut:Luz.Motion.glassIn
    }
    /// A drop of glass under the header; solid over Jam.
    @ViewBuilder private var toast: some View {
        if let toast=session.toast{
            Label(LocalizedStringKey(toast),systemImage:toast=="Undo" ? "arrow.uturn.backward":toast=="Redo" ? "arrow.uturn.forward":"checkmark.circle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).padding(.horizontal,16).padding(.vertical,10)
                .luzGlass()
                .glassEffectTransition(Luz.uiTesting ? .identity:.materialize)
                .environment(\.luzSolidChrome,solidChrome)
                .padding(.top,headerHeight+8).transition(Luz.uiTesting ? .identity:.opacity)
                .accessibilityAddTraits(.updatesFrequently).allowsHitTesting(false)
        }
    }
    var body: some View {
        // 61 · I: `TabletLayout.decide` picks the tablet shell on iPad windows from 700 pt; every iPhone and narrow
        // iPad window renders `stage`, today's view tree, unchanged.
        TabletRoot(session:session){stage}
        .modifier(StudioTourAndPrewarm(session:session,prewarm:$prewarm,reduceMotion:reduceMotion))
        // 60: the low-latency mode follows Jam, Perform and recording (group L); off unless switched on.
        .task{LowLatencyController.shared.attach(session)}
        .sheet(item:$session.sheet,onDismiss:{if let url=session.exportedURL{session.shareURL=url;session.exportedURL=nil}}){sheet in sheetView(sheet)}
        .sheet(isPresented:Binding(get:{session.shareURL != nil},set:{if !$0 {session.shareURL=nil}}),onDismiss:{session.finishSharing()}){if let url=session.shareURL{ShareView(url:url)}}
        // 56 · A quick export has no sheet to close, so its file goes to the share sheet here.
        // A quick export from the Export button's menu: a MIDI file can be ready before the menu
        // has finished closing, and a share sheet presented then never appears. Wait for it.
        .onChange(of:session.exportedURL){_,url in if session.quickExporting,let url{session.quickExporting=false;session.exportedURL=nil;Task{@MainActor in try? await Task.sleep(for:.milliseconds(600));session.shareURL=url}}}
        .onChange(of:session.exportError){_,error in if session.quickExporting,let error{session.quickExporting=false;session.message=error;session.exportError=nil}}
        .alert("La Grilla",isPresented:Binding(get:{session.message != nil},set:{if !$0{session.message=nil}})){
            // U46: a message with a fix offers it as a button.
            if let action=MessageAction.suggested(for:session.message ?? ""){Button(action.title){action.perform(in:session)}.accessibilityIdentifier("message.action")}
            Button("OK"){session.message=nil}
        }message:{Text(LocalizedStringKey(session.message ?? ""))}
        // U16: a late route (Bluetooth, AirPlay, a measured delay over 60 ms) is named before recording.
        .alert("Record over this route?",isPresented:$session.routeWarningPending){
            Button("Record anyway"){session.recordAnyway()}.accessibilityIdentifier("route.record-anyway")
            // 60: the latency lab measures the route (group L); Bluetooth gets its explanation there.
            Button(LatencyCopy.text("Check latency")){session.routeWarningPending=false;LatencyLabRoute.open(session)}.accessibilityIdentifier("route.check-latency")
            Button("Cancel",role:.cancel){session.routeWarningPending=false}
        }message:{Text("\(Text(LocalizedStringKey(session.routeKind.title))) adds about \(session.routeLatencyDisplay.milliseconds) ms, so recorded hits may land late. Wired headphones or the speaker are better for recording.")}

    }
    /// 58-LG: a partial-detent sheet shows the system glass, a full editor stays graphite; the
    /// mini transport floats in a safeAreaBar; Perform is solid like Jam.
    private func sheetView(_ sheet:Session.Sheet)->some View {
        sheetScreen(sheet).frame(maxHeight:.infinity)
            .modifier(SheetTransportBar(sheet:sheet,session:session))
            .modifier(SheetZoom(sheet:sheet,namespace:sheetZoom)).modifier(StudioQATypeSize())
            .scrollContentBackground(.hidden).tint(.mint).presentationDragIndicator(.visible)
            .luzSheet(sheet.luzSheetStyle)
            .modifier(TabletSheetSizing(sheet:sheet)) // 61 · I: .page and .form sizes on iPad (design §4.6); nothing on iPhone
            .environment(\.luzSolidChrome,sheet == .perform || sheet == .karaoke || sheet == .backingMode || sheet == .tapeLooper)
    }
    @ViewBuilder private func sheetScreen(_ sheet:Session.Sheet)->some View {
        switch sheet {
        case .projects: ProjectsView(session:session)
        case .trackBuilder: TrackBuilderView(session:session)
        case .newProject: NewProjectView(session:session)
        case .export: ExportView(session:session)
        case .settings: SettingsView(session:session)
        case .gettingStarted: GettingStartedView(close:{session.sheet=nil},tour:{Task{await session.startTour()}},start:{path in session.sheet=nil;session.startWelcomePath(path)})
        case .bass: BassView(session:session)
        case .sections: SectionsView(session:session)
        case .notes: PianoRollView(session:session)
        case .harmony: HarmonyLabView(session:session)
        case .assistant: AssistantView(session:session)
        case .voice: VoiceToMIDIView(session:session)
        case .perform: PerformView(session:session)
        case .midiDevices: MIDIDevicesView(session:session)
        case .palettes: PaletteView(session:session)
        case .history: HistoryView(session:session)
        case .versions: VersionsView(session:session)
        case .trash: TrashView(session:session)
        case .commands: CommandPaletteView(session:session)
        case .variations: VariationsView(session:session)
        case .comp: CompView(session:session)
        case .chordImport: ChordImportView(session:session)
        case .melodyIdeas: MelodyIdeasView(session:session)
        case .lyrics: LyricsView(session:session)
        case .master: MasterAssistView(session:session)
        case .mood: MoodProgressionsView(session:session)
        case .doctor: ArrangementDoctorView(session:session)
        case .earTraining: EarTrainingView(session:session)
        case .whatsNew: WhatsNewView(session:session)
        case .coNotes: CoAuthorNotesView(session:session)
        case .vj: StageVJView(session:session)
        case .help: HelpView(session:session)
        case .grooves: StarterGroovesView(session:session)
        case .beatMachine: BeatMachineView(session:session)
        case .tuner: TunerView(session:session)
        case .markers: MarkersView(session:session)
        case .automation: AutomationEditorView(session:session)
        case .course: HarmonyCourseView(session:session)
        case .audioTracks: AudioTracksView(session:session)
        case .plugins: PluginsView(session:session)
        case .arpeggiator: ArpeggiatorView(session:session)
        case .backing: BackingSheet(session:session)
        case .aiComposer: ClaudeComposerView(session:session,initialText:session.composerIdea)
        case .scalePicker: ScalePickerView(session:session)
        case .restyle: RestyleView(session:session)
        case .melodyWriter: MelodyWriterView(session:session,selectedBars:session.generatorBars)
        case .phraseBacking: PhraseBackingView(session:session,selectedBars:session.generatorBars)
        case .partVariants: PartVariantsView(session:session)
        case .continueIdea: ContinueIdeaView(session:session)
        case .rhythmTrainer: RhythmTrainerView(session:session)
        case .teacher: TeacherView(session:session)
        case .bandSheet: BandSheetView(session:session)
        case .barEdit: if let bars=session.barEditBars{BarEditView(session:session,bars:bars)}
        case .lyricsForm: LyricsFormView(session:session)
        case .explainSong: ExplainSongView(session:session)
        case .mixWords: MixWordsView(session:session)
        case .publishText: PublishTextView(session:session)
        case .studioMix: StudioMixSheet(session:session)
        case .soundPacks: SoundPacksView(session:session)
        case .wholeSong: WholeSongView(session:session)
        case .loops: LoopsSheet(session:session)
        // 85: how the drums are played.
        case .drumTouch: GrooveSheet(session:session)
        case .dynamics: DynamicsView(session:session)
        case .practicePlayer: PracticePlayerView(session:session)
        // 61 · T: "Any song", the stems panel, chords and notes from a stem; P: karaoke (solid, like Perform); J: the room.
        case .stems: StemsHomeView(session:session)
        case .stemMix: StemMixSheet(session:session)
        case .karaoke: KaraokeView(session:session)
        case .stemNotes: StemNotesView(session:session)
        case .room: RoomView(session:session)
        case .roomPanel: RoomPanel(session:session)
        case .studioTake: StudioTakeView(session:session)
        // 69 · Backing mode (solid, like Perform).
        case .backingMode: BackingModeView(session:session)
        case .tapeLooper: TapeLooperView(session:session)
        }
    }
    /// Grid, Jam and Mixer replace each other with a short cross-fade and settle (no blur:
    /// these are full screens and the transition must stay cheap). Not clipped: the content
    /// scrolls on under the floating bars.
    private var workspaceStage: some View {
        ZStack{
            workspace.id(session.tab)
                .transition(Luz.uiTesting ? .identity:reduceMotion ? .opacity:.opacity.combined(with:.scale(scale:0.985)))
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    @ViewBuilder var workspace: some View {
        switch session.tab {
        case 1: JamView(session:session)
        case 2: MixerView(session:session)
        default: GridView(session:session)
        }
    }
    private var compactHeader:some View {HStack(spacing:8){
        projectsButton
        Button{session.openProjectSettings()}label:{VStack(alignment:.leading,spacing:4){Text(session.displayProject.name).font(.headline).lineLimit(1);Text("\(Int(session.displayProject.bpm)) BPM · \(displayedKeyName)").font(.caption).foregroundStyle(.secondary)}}.buttonStyle(StudioQuietButtonStyle()).frame(maxWidth:.infinity,alignment:.leading)
        headerActions
    }.padding(.horizontal,8).frame(minHeight:58)}
    /// 56 · Touch and hold Export: the common files go straight to the share sheet.
    @ViewBuilder private var quickExportMenu:some View {
        Button("Song as MIDI",systemImage:"pianokeys"){session.finishTake();session.quickExport(.midi)}
        Button("Song as WAV",systemImage:"waveform"){session.finishTake();session.quickExport(.wav)}
        Button("This part as WAV",systemImage:"rectangle.split.3x1"){session.finishTake();session.quickExport(.wav,range:session.section.start..<session.section.start+session.section.length)}
        Button("For Ableton and other DAWs",systemImage:"square.stack.3d.up"){session.finishTake();session.quickExport(.dawproject)}
        // 70 · The neural network's studio version of the song.
        Button(StudioCopy.text("Studio version (AI)"),systemImage:"sparkles"){session.presentEditor(.studioTake)}
        Button("More…",systemImage:"ellipsis"){session.finishTake();session.exportTake=nil;session.sheet = .export}
    }
    /// Landscape: the transport and tabs in a column of glass groups on the right.
    // 58-LG: the glass shapes stand LuzGlass.gap apart, wider than the container's blend spacing, so they
    // stay separate at rest (closer than LuzGlass.spacing they would melt into one).
    private var compactSidebar:some View {VStack(spacing:LuzGlass.gap){
        LuzPlayKey(playing:session.audio.playing,diameter:52){session.togglePlay()}
        LuzGlassGroup{
            IconButton(symbol:"backward.end.fill",label:"Return to start",onGlass:true){session.rewind()}
            IconButton(symbol:session.recording ? "stop.circle.fill":"record.circle",label:session.recording ? "Finish drum take":"Record drums",color:.record,onGlass:true){session.record()}.disabled(session.performance.contextActive).opacity(session.performance.contextActive ? 0.35:1)
        }
        LuzGlassGroup{
            TransportLoopButton(session:session) // 66: a tap toggles (off keeps the bars); touch and hold: skip, play on, remove
            Button{if session.performance.contextActive{session.sheet = .perform}}label:{CompactPosition(audio:session.audio,bpm:session.project.bpm).frame(minWidth:44,minHeight:44)}.buttonStyle(StudioQuietButtonStyle(plate:false)).accessibilityIdentifier("perform.transport").runtimeTraceValue(session)
        }
        StudioTabBar(session:session,puck:tabPuck,vertical:true)
        Spacer(minLength:0)
    }.padding(.top,6).padding(.horizontal,4).frame(width:104).frame(maxHeight:.infinity,alignment:.top)}
    @ViewBuilder private var historyMenu:some View {
        Button("Edit history",systemImage:"clock.arrow.circlepath"){session.sheet = .history}
        Button("Song versions",systemImage:"bookmark"){session.sheet = .versions}
        Button("Recently deleted",systemImage:"trash"){session.sheet = .trash}
    }
    @ViewBuilder private var tourCard:some View{
        if let tour=session.tour{DemoTourCard(session:session,tour:tour).transition(Luz.Transition.drop(reduceMotion))}
    }
    private var saveColor: Color {
        if session.saveError != nil { return .record }
        return session.saving || session.savedRevision != session.project.revision ? .muted : .mint
    }
    /// The title and tempo float without a plate over the scroll edge effect; the actions are glass.
    var header: some View {
        HStack(spacing:8){
            if !oneHand{projectsButton}
            VStack(alignment:.leading,spacing:0){
                HStack(spacing:6){
                    Text(session.displayProject.name).font(StudioTypography.title).tracking(-0.5).lineLimit(1)
                    saveStatus
                }
                tempoButton
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !oneHand{headerActions}
        }.padding(.horizontal,12).padding(.top,density.space(8)).padding(.bottom,density.space(6))
    }
    // Luz: a status symbol, not colour alone.
    // U26: the status opens a card with the time, Save now, going back and a copy.
    private var saveStatus:some View{
        Button{saveCard=true}label:{
            Image(systemName:session.saveError != nil ? "exclamationmark.triangle.fill":session.saving || session.savedRevision != session.project.revision ? "circle.dotted":"checkmark.circle.fill")
                .font(StudioTypography.index).foregroundStyle(saveColor)
                .contentTransition(.symbolEffect(.replace))
                .luzConfirm(session.savedRevision)
                .frame(minWidth:28,minHeight:28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizedStringKey(session.saveError != nil ? "Save failed":session.saving ? "Saving…":session.savedRevision==session.project.revision ? "Saved on this iPhone":"Unsaved changes"))
        .accessibilityHint(Text("Shows when the song was saved"))
        .accessibilityIdentifier("studio.save-status")
        .popover(isPresented:$saveCard){SaveCard(session:session).presentationCompactAdaptation(.popover)}
    }
    private var tempoButton:some View{
        Button{session.openProjectSettings()}label:{
            HStack(spacing:5){
                Text("\(Int(session.displayProject.bpm)) BPM").monospacedDigit().luzNumeric(session.displayProject.bpm).animation(Luz.Motion.snap,value:Int(session.displayProject.bpm)).accessibilityIdentifier("studio.tempo")
                Text("·").accessibilityHidden(true)
                Text(displayedKeyName)
                Image(systemName:"chevron.down").font(.system(.caption2, weight: .semibold)).accessibilityHidden(true)
            }.font(StudioTypography.detail).foregroundStyle(.secondary).lineLimit(1)
                .frame(minHeight:44,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(StudioQuietButtonStyle()).luzZoomSource(Session.Sheet.settings,in:sheetZoom)
    }
    /// The project mark stays a matte tile: it is the logo, not a control surface.
    private var projectsButton:some View{
        Button{session.sheet = .projects}label:{
            StudioMark().frame(width:44,height:44)
                .background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
                .overlay{RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous).strokeBorder(Color.outline.opacity(0.7),lineWidth:0.75)}
        }.buttonStyle(StudioQuietButtonStyle()).luzZoomSource(Session.Sheet.projects,in:sheetZoom).accessibilityLabel("Projects")
    }
    /// Undo/Redo and Search/Export: two glass capsules, a gap apart so they stay separate at rest.
    private var headerActions:some View{
        HStack(spacing:LuzGlass.gap){
            LuzGlassGroup{
                HStack(spacing:0){
                    IconButton(symbol:"arrow.uturn.backward",label:"Undo",onGlass:true){session.undo()}
                        .disabled(!session.history.canUndo || session.recording || session.armed).opacity(session.history.canUndo ? 1:0.3)
                    IconButton(symbol:"arrow.uturn.forward",label:"Redo",onGlass:true){session.redo()}
                        .disabled(!session.history.canRedo || session.recording || session.armed).opacity(session.history.canRedo ? 1:0.3)
                }
                // U6 · U7: a long press on Undo/Redo opens the history and the song versions.
                .contextMenu{historyMenu}
            }
            LuzGlassGroup{
                IconButton(symbol:"magnifyingglass",label:"Search actions",onGlass:true){session.sheet = .commands}
                    .keyboardShortcut("k",modifiers:.command).accessibilityIdentifier("commands.open")
                IconButton(symbol:"square.and.arrow.up",label:"Export",onGlass:true){session.finishTake();session.exportTake=nil;session.sheet = .export}
                    .luzZoomSource(Session.Sheet.export,in:sheetZoom).accessibilityIdentifier("export.open")
                    // 56 · Touch and hold Export: the common files go straight to the share sheet.
                    .contextMenu{quickExportMenu}
            }
        }
    }
    /// U14 · In one-hand mode the projects, Undo/Redo, search and export buttons sit above the transport.
    private var oneHandBar:some View{
        HStack(spacing:8){
            projectsButton
            Spacer(minLength:0)
            headerActions
        }.padding(.horizontal,4).accessibilityElement(children:.contain).accessibilityIdentifier("studio.one-hand-bar")
    }
    /// The counter, Play and Rewind · Record · Loop: three glass shapes a gap apart.
    var transport: some View {
        HStack(spacing:LuzGlass.gap){
            LuzGlassGroup{
                Button{if session.performance.contextActive{session.sheet = .perform}}label:{TransportReadout(session:session).padding(.leading,18).padding(.trailing,4)}
                    .buttonStyle(StudioQuietButtonStyle(plate:false)).luzZoomSource(Session.Sheet.perform,in:sheetZoom).accessibilityIdentifier("perform.transport")
                    .runtimeTraceValue(session)
                    .overlay(alignment:.bottomTrailing){HandsFreeIndicator(session:session).padding(.trailing,8).padding(.bottom,8)} // 60 · G: hands-free glyph, its own element
                // 66 · Undo in the transport capsule (guidelines report); touch and hold for Redo and the history.
                TransportUndoButton(session:session).padding(.trailing,4)
            }
            LuzPlayKey(playing:session.audio.playing){session.togglePlay()}
            LuzGlassGroup{
                IconButton(symbol:"backward.end.fill",label:"Return to start",color:.secondary,onGlass:true){session.rewind()}
                IconButton(symbol:session.recording ? "stop.circle.fill":"record.circle",label:session.recording ? "Finish drum take":"Record drums",color:.record,onGlass:true){session.tab=1;session.record()}.luzBreathe(session.armed)
                    .background(session.recording || session.armed ? Color.record.opacity(0.16):Color.clear,in:Circle())
                    .disabled(session.performance.contextActive).opacity(session.performance.contextActive ? 0.35:1)
                TransportLoopButton(session:session) // 66: a tap toggles (off keeps the bars); touch and hold: skip, play on, remove
            }
        }.padding(.top,density.space(4))
    }
    /// The console: one-hand bar, quick bar, transport and tabs, each floating on its own glass. 84: the transport and the
    /// tabs share a container; the rows that come and go stand outside it with glass of their own (see `studioLayout`).
    private var dock: some View {
        VStack(spacing:LuzGlass.gap){
            if oneHand{GlassEffectContainer(spacing:LuzGlass.spacing){oneHandBar}}
            HeardCommandRow(session:session) // 60 · G: "Heard …" with Undo, the console's top row (not an overlay)
            QuickBar(session:session).disabled(recordLocked)
            TransportLoopChip(session:session) // 65: "⟲ Intro · 1–4 · Play on" while a loop holds part of the song
            // 85: outside the container: it goes for a drum take and in a performance, and comes back as Perform's sheet closes into the transport.
            TransportScrubber(session:session) // 77 · drag to any second of the song; Stop keeps the place
            GlassEffectContainer(spacing:LuzGlass.spacing){
                VStack(spacing:LuzGlass.gap){
                    transport
                    StudioTabBar(session:session,puck:tabPuck)
                }
            }
        }.padding(.horizontal,8).padding(.top,6).padding(.bottom,4)
        .animation(Luz.Motion.glass(Luz.Motion.glassIn,reduceMotion:reduceMotion || Luz.uiTesting),value:session.partLoop)
    }
}

/// 58-LG · The floating bars of the shell: hierarchical text over glass and the scroll edge
/// effect; over Jam the chrome is solid, so an ink backdrop keeps the pads from showing through.
private struct StudioChrome: ViewModifier {
    let solid: Bool
    let edge: Edge.Set
    func body(content: Content) -> some View {
        content
            .foregroundStyle(.primary)
            .environment(\.luzSolidChrome, solid)
            .background { if solid { Color.ink.ignoresSafeArea(edges: edge) } }
    }
}

/// Grid, Jam and Mixer on one glass capsule (plan §4.1: our own bar, built from real glass). The
/// puck is a fill that slides to the chosen tab. Dragging along the bar, it follows the finger,
/// stretches toward it and settles where the finger lifts (58-LG §3а).
///
/// 66 · Tabs only navigate (HIG Tab bars): a tab never plays, records or opens a sheet, is never
/// hidden or disabled (not even by the recording lock), keeps a one-word label and a filled symbol.
/// The transport is the bar's accessory: the row right above it in portrait, beside it in the
/// landscape column, in the mini transport on sheets. Why it is not the system `TabView` with
/// `tabViewBottomAccessory` and `tabBarMinimizeBehavior(.onScrollDown)` (December 2026 report,
/// re-checked against BUILD58_LIQUID_GLASS §4.1, see DESIGN_SYSTEM_RU §1.1): the system bar is always
/// glass (Jam's chrome must be solid), stays at the bottom in iPhone landscape (our column on the right
/// keeps the grid's height), has no density sizes and labels under the 11 pt floor, keeps all three
/// heavy screens alive, and minimizing on scroll would hide the tabs while the grid is edited.
private struct StudioTabBar: View {
    @Bindable var session: Session
    let puck: Namespace.ID
    var vertical = false
    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var drag: CGFloat = 0
    @State private var stretch = LuzStretch.rest
    @State private var length: CGFloat = 0
    /// Nil until a drag's first move picks its axis.
    @State private var sliding: Bool?
    /// True during a slide and just after, so the release does not also tap a tab.
    @State private var slid = false
    private let tabs: [(symbol: String, label: LocalizedStringKey)] = [
        ("square.grid.3x3", "Grid"), ("square.grid.2x2", "Jam"), ("slider.vertical.3", "Mixer")
    ]

    var body: some View {
        stack
            .padding(4)
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in length = width }
            .luzGlass(in: LuzGlass.dock)
            .simultaneousGesture(slide, including: vertical ? .subviews : .all)
            // 66: the bar is one container of three tab buttons (Grid, Jam, Mixer keep their labels as ids).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("studio.tabs")
    }

    @ViewBuilder private var stack: some View {
        if vertical { VStack(spacing: 4) { buttons } } else { HStack(spacing: 4) { buttons } }
    }

    private var buttons: some View {
        ForEach(tabs.indices, id: \.self) { index in tab(index) }
    }

    private func tab(_ index: Int) -> some View {
        let selected = session.tab == index
        return Button { select(index) } label: {
            HStack(spacing: 7) {
                // 66 · HIG Tab bars: filled symbols on every tab; the puck, the label's weight and the lime mark show the choice.
                Image(systemName: tabs[index].symbol).font(StudioTypography.icon).accessibilityHidden(true)
                    .symbolVariant(.fill)
                Text(tabs[index].label).font(StudioTypography.label)
            }
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, minHeight: density.height)
            .background { if selected { puckView } }
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false, swell: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Luz: one puck slides to the selected tab, a light fill with a lime stroke (stronger with Increase Contrast).
    private var puckView: some View {
        Capsule(style: .continuous).fill(Color.studioText.opacity(contrast == .increased ? 0.24 : 0.12))
            .overlay(alignment: .bottom) { Capsule().fill(Color.mint).frame(width: 16, height: 2).padding(.bottom, 3) }
            .luzStretch(stretch)
            .offset(x: drag)
            .matchedGeometryEffect(id: "tab", in: puck)
    }

    private func select(_ index: Int) {
        guard !slid, session.tab != index else { return }
        withAnimation(Luz.Motion.glass(Luz.Motion.glassSlide, reduceMotion: reduceMotion)) { session.tab = index }
        Luz.Haptics.selection()
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in slideChanged(value) }
            .onEnded { value in slideEnded(value) }
    }

    private func slideChanged(_ value: DragGesture.Value) {
        if sliding == nil { sliding = abs(value.translation.width) > abs(value.translation.height) }
        guard sliding == true, length > 0 else { return }
        slid = true
        guard !reduceMotion else { return }
        let segment = length / CGFloat(tabs.count)
        let current = CGFloat(session.tab)
        let reach = min((CGFloat(tabs.count) - 1 - current) * segment, max(-current * segment, value.translation.width))
        let lag = LuzStretch.lag(velocity: value.velocity.width)
        withAnimation(Luz.Motion.drag) { drag = reach; stretch = LuzStretch(lag: lag, size: segment) }
    }

    private func slideEnded(_ value: DragGesture.Value) {
        let wasSliding = sliding == true
        sliding = nil
        guard wasSliding, length > 0 else { return }
        let index = min(tabs.count - 1, max(0, Int(value.location.x / (length / CGFloat(tabs.count)))))
        withAnimation(Luz.Motion.glass(Luz.Motion.glassSettle, reduceMotion: reduceMotion)) { drag = 0; stretch = .rest }
        if index != session.tab {
            withAnimation(Luz.Motion.glass(Luz.Motion.glassSlide, reduceMotion: reduceMotion)) { session.tab = index }
            Luz.Haptics.selection()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { slid = false }
    }
}

/// Only this view reads the 30 Hz transport tick, so the studio shell does not re-render with it.
private struct TransportReadout: View {
    @Bindable var session: Session
    private var transportStatus: LocalizedStringKey {
        if session.performance.contextActive {
            return session.performance.recording ? "REC · PERFORM":session.performance.replaying ? "TAKE REPLAY":"PERFORM"
        }
        return session.armed ? "COUNT IN":session.recording ? "REC · DRUMS":session.pending ? "PENDING · NEXT BAR":session.audio.playing ? "PLAYING":"STOPPED"
    }
    var body: some View {
        VStack(alignment:.leading,spacing:4){
            // 66: with Undo in the capsule a narrow phone may lack room for the beat dots; the counter keeps its digits.
            ViewThatFits(in:.horizontal){
                HStack(alignment:.center,spacing:8){counter;beatDots}
                counter
            }
            Text(transportStatus).font(StudioTypography.detail)
                .foregroundStyle(session.recording || session.armed ? AnyShapeStyle(Color.record):AnyShapeStyle(.secondary)).lineLimit(1)
        }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
    }
    private var counter:some View{
        Text(String(format:"%02d : %d",Int(session.audio.tick)/barTicks+1,Int(session.audio.tick)%barTicks/ppq+1))
            .font(StudioTypography.readout).tracking(-1).monospacedDigit().lineLimit(1).fixedSize()
    }
    private var beatDots:some View{
        HStack(spacing:2){
            ForEach(0..<4,id:\.self){beat in
                Capsule().fill(session.audio.playing && Int(session.audio.tick)%barTicks/ppq == beat ? (session.armed || session.recording ? Color.record:Color.mint):Color.studioText.opacity(0.18))
                    .frame(width:4,height:beat == 0 ? 14:10)
            }
        }.accessibilityHidden(true)
    }
}

/// U21 · U23 · Play, stop and undo without closing an editor sheet. 58-LG: it floats in the
/// sheet's safeAreaBar without a plate; Undo/Redo share a glass capsule, Play is the lime action.
struct SheetMiniTransport: View {
    @Bindable var session: Session
    /// Lime Play only where the sheet has no lime action of its own.
    var prominentPlay = true
    var body: some View {
        HStack(spacing: LuzGlass.gap) {
            LuzGlassGroup {
                IconButton(symbol: "arrow.uturn.backward", label: "Undo", onGlass: true) { session.undo() }
                    .disabled(!session.history.canUndo || session.recording || session.armed).accessibilityIdentifier("sheet.undo")
                IconButton(symbol: "arrow.uturn.forward", label: "Redo", onGlass: true) { session.redo() }
                    .disabled(!session.history.canRedo || session.recording || session.armed).accessibilityIdentifier("sheet.redo")
            }
            Spacer(minLength: 4)
            CompactPosition(audio: session.audio, bpm: session.project.bpm).foregroundStyle(.secondary)
            playButton
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var playButton: some View {
        let playing = session.audio.playing, lime = prominentPlay && !playing
        return Button { session.togglePlay() } label: {
            Image(systemName: playing ? "stop.fill" : "play.fill").font(.headline).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(lime ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
                .frame(width: 44, height: 44)
        }
        .luzFloatingAction(prominent: lime)
        .buttonBorderShape(.circle)
        .disabled(session.harmonyPreview)
        .accessibilityLabel(LocalizedStringKey(playing ? "Stop" : "Play"))
        .accessibilityIdentifier("sheet.play")
    }
}
/// Bar:beat for the landscape sidebar, isolated from the shell body.
struct CompactPosition: View {
    let audio: AudioController
    var bpm: Double = 120
    /// U68: minutes and seconds instead of bar and beat.
    @AppStorage("studio.showSeconds") private var showSeconds=false
    var body: some View {
        if showSeconds, audio.sampleRate > 0 {
            let seconds = Int(Double(audio.tick) / Double(ppq) * 60 / max(1, bpm))
            Text(String(format:"%d:%02d", seconds / 60, seconds % 60)).font(StudioTypography.index).monospacedDigit()
        } else { barBeat }
    }
    private var barBeat: some View {
        Text(String(format:"%02d:%d",Int(audio.tick)/barTicks+1,Int(audio.tick)%barTicks/ppq+1)).font(StudioTypography.index).monospacedDigit()
    }
}

/// U21 · U23 · The mini transport floats in the sheet's bottom safeAreaBar, only on the sheets
/// that have one. 58-LG QA: every other sheet gets no bar at all; an empty bar still claimed the
/// strip above the home indicator, so the last rows of Settings, Backing and the generators did
/// not take a tap there.
/// The Harmony lab carries its mini transport in its own action dock (`HarmonyLabView`): a bar out
/// here does not lift the dock inside the sheet's NavigationStack, so it was drawn over Generate
/// and Apply (both at y 852-914) and took their taps, the overlap 10e5816 had already fixed once.
private struct SheetTransportBar: ViewModifier {
    let sheet: Session.Sheet
    let session: Session
    @ViewBuilder func body(content: Content) -> some View {
        // Palettes and Lyrics have their own lime action (Apply palette, Save and place), so Play
        // stays regular glass there: one lime action per screen. On Bass, Play is the one.
        if [.bass, .palettes, .lyrics].contains(sheet) {
            content.safeAreaBar(edge: .bottom, spacing: 0) { SheetMiniTransport(session: session, prominentPlay: sheet == .bass) }
        } else {
            content
        }
    }
}

/// Only sheets opened from a visible control zoom out of it; the rest keep the
/// standard sheet motion (a zoom without a source would have nowhere to return).
private struct SheetZoom: ViewModifier {
    let sheet: Session.Sheet
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        switch sheet {
        case .projects, .export, .settings, .perform: content.luzZoomDestination(sheet, in: namespace)
        default: content
        }
    }
}

/// U28 · A hardware keyboard on iPhone: space plays, R records, L loops, 1–3 switch tabs,
/// ⌘Z / ⇧⌘Z undo and redo, F focuses the section. Hold ⌘ to see them.
private struct StudioKeyCommands: View {
    @Bindable var session: Session
    var body: some View {
        // Labels differ from the visible buttons so UI tests and Full Keyboard Access
        // never see two "Undo" or "Record drums" buttons.
        Group {
            Button("Play or stop") { session.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("Start a drum take") { session.tab = 1; session.record() }.keyboardShortcut("r", modifiers: [])
            Button("Loop on or off") { session.toggleLoop() }.keyboardShortcut("l", modifiers: [])
            Button("Focus or leave the section") { session.toggleFocus() }.keyboardShortcut("f", modifiers: [])
            Button("Undo the last change") { session.undo() }.keyboardShortcut("z", modifiers: .command).buttonRepeatBehavior(.enabled)
            Button("Redo the last change") { session.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).buttonRepeatBehavior(.enabled)
            Button("Repeat the last action") { session.run(.repeatLast) }.keyboardShortcut("y", modifiers: .command)
            // I53: page-turner pedals send Page Down / Page Up.
            Button("Start a drum take (pedal)") { session.tab = 1; session.record() }.keyboardShortcut(.pageDown, modifiers: [])
            Button("Undo the last change (pedal)") { session.undo() }.keyboardShortcut(.pageUp, modifiers: [])
            Button("Open Grid") { session.tab = 0 }.keyboardShortcut("1", modifiers: .command)
            Button("Open Jam") { session.tab = 1 }.keyboardShortcut("2", modifiers: .command)
            Button("Open Mixer") { session.tab = 2 }.keyboardShortcut("3", modifiers: .command)
        }
        // 84: a key or a pedal held too long must not start a take and stop it again; only ⌘Z and ⇧⌘Z go on.
        .buttonRepeatBehavior(.disabled)
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        .disabled(session.sheet != nil)
    }
}

/// U56 · A beat you can see: a bar at the top lights on every beat, brighter on the first.
private struct VisualMetronome: View {
    let session: Session
    var body: some View {
        let position = Int(session.audio.tick)
        let beat = (position % barTicks) / ppq
        let phase = Double(position % ppq) / Double(ppq)
        Rectangle()
            .fill(beat == 0 ? Color.mint : Color.harmony)
            .opacity(max(0, 1 - phase * 2.5))
            .frame(height: beat == 0 ? 8 : 5)
            .ignoresSafeArea(edges: .top)
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
    }
}

/// U58 · With VoiceOver on, each new bar is announced while playing (at most once per bar).
private struct BarAnnouncer: View {
    let audio: AudioController
    @State private var announced = -1
    var body: some View {
        let bar = audio.playing ? Int(audio.tick) / barTicks + 1 : -1
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: bar) { _, value in
                guard value > 0, value != announced, UIAccessibility.isVoiceOverRunning else { return }
                announced = value
                UIAccessibility.post(notification: .announcement, argument: String(format: NSLocalizedString("Bar %lld", comment: "VoiceOver position"), value))
            }
    }
}

/// U11 · U49 · Tour events from opening screens, the signpost for the mixer and the one-time
/// prewarm of the heavy screens (kept out of `StudioView.body` for the type checker).
private struct StudioTourAndPrewarm: ViewModifier {
    let session: Session
    @Binding var prewarm: Bool
    let reduceMotion: Bool
    func body(content: Content) -> some View {
        content
        // U11: opening Voice, Mixer and Export finishes those tour steps.
            .onChange(of:session.sheet){_,sheet in if sheet == .voice{session.tourEvent(.voiceOpened)}else if sheet == .export{session.tourEvent(.exportOpened)}}
            .onChange(of:session.tab){_,tab in if tab == 2{StudioSignposts.beginMixer();session.tourEvent(.mixerOpened)}}
        // U49: build the mixer and piano roll once out of sight, shortly after launch.
            .background{if prewarm{SheetPrewarm(session:session)}}
            .task{
                guard !Luz.uiTesting || ProcessInfo.processInfo.arguments.contains("--prewarm") else{return}
                try? await Task.sleep(for:.seconds(1.5))
                guard session.sheet == nil,!session.audio.playing else{return}
                prewarm=true
                try? await Task.sleep(for:.milliseconds(400))
                prewarm=false
            }
            .animation(reduceMotion ? nil:Luz.Motion.morph,value:session.tour)
    }
}
