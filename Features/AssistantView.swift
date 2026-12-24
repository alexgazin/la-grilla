import SwiftUI
import MusicDomain

/// 59 · Who answers: Claude (exact commands still go first, on this iPhone) or only the commands
/// on this iPhone.
enum AssistantMode: String, CaseIterable {
    case claude, commands
    var title: String { switch self { case .claude: "Claude"; case .commands: "Commands" } }
}

struct AssistantView:View {
    @Bindable var session:Session
    @AppStorage("studio.pitchSpelling") private var pitchSpelling=PitchSpelling.automatic.rawValue
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var dynamicType
    @FocusState private var focused:Bool
    private static let generateAnchor="assistant.generate.anchor"
    @State private var input=""
    @State private var generatedInput=""
    @State private var proposal:AssistantProposal?
    /// U69: what was asked before (newest last), kept on this iPhone.
    @AppStorage("assistant.recentPrompts") private var recentPromptsRaw="[]"
    private var recentPrompts:[String]{(try? JSONDecoder().decode([String].self,from:Data(recentPromptsRaw.utf8))) ?? []}
    @State private var candidate:Project?
    @State private var proposalSource:Project?
    // Build 45: an edit of the open project described in words.
    @State private var songEditPlan:SongEditPlan?
    @State private var songEditCandidate:Project?
    @State private var songEditSource:Project?
    @State private var error:String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ambiguous=false
    @State private var previewB=false
    /// The language of the examples: the interface's at first (84: they were Russian in an English app too).
    @State private var language=AssistantExampleLanguage.interface
    /// 59: Claude for edits, mix words and new songs; exact commands stay on this iPhone.
    @State private var claude=AssistantClaude()
    @State private var mode:AssistantMode = .claude
    @State private var showClaudeSetup=false
    /// A new song asked while Claude isn't connected: what the offline builder would read.
    @State private var offlineBrief:TrackBrief?
    /// 84: such a song in words the builder can't read: the composer on this iPhone takes them.
    @State private var composeHere=false
    /// U19: how far "Another way" may move from the first answer (0 careful … 1 bold).
    @AppStorage("assistant.boldness") private var boldness=0.5
    @State private var variationAttempt=0
    @State private var showExamples=false
    /// 66: the Claude sheet opens at half height (the grid stays in sight, the bars a proposal
    /// changes outlined on it) and grows while typing and for the long reviews.
    @State private var detent:PresentationDetent = .medium
    private static let resultAnchor="assistant.claude-result"
    /// 66: the example commands this iPhone does for this song and part (worked out once per change, not per keystroke).
    @State private var quickExamples:[String]=[]
    private var busy:Bool{claude.request.isWorking}
    var body: some View {
        NavigationStack {
            ScrollViewReader{proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    AssistantClaudeHeader(ready:claude.ready,commandsOnly:mode == .commands)
                    sectionLine
                    starters
                    inputArea
                    // Right under the text, so it stays above the keyboard while typing.
                    // 60 · Voice 2.0 (group G): "Speak" next to the lime action; the text lands in the field, the musician sends it.
                    HStack(spacing:8){SpeechTalkButton(session:session,entry:.assistant,size:48,onPartial:{input=$0}){input=$0}
                    Button{generate()}label:{Label(LocalizedStringKey(mode == .claude ? "Ask Claude":"Review command"),systemImage:"sparkles")}.buttonStyle(StudioActionStyle()).disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || busy).accessibilityIdentifier("assistant.generate").id(Self.generateAnchor)}
                    SpeechStatus(session:session,entry:.assistant)
                    examplesToolbar
                    StudioSegments(title:"Assistant mode",selection:$mode,options:AssistantMode.allCases.map{($0,LocalizedStringKey($0.title))})
                    errorBlock
                    claudeBlock
                    reviews
                }
                // Luz: proposals rise in; the motion follows the state, never the typing.
                .animation(reduceMotion ? .easeOut(duration:0.15):Luz.Motion.morph,value:proposal==nil)
                .animation(reduceMotion ? .easeOut(duration:0.15):Luz.Motion.morph,value:songEditPlan==nil)
                .animation(reduceMotion ? nil:Luz.Motion.snap,value:error)
                .padding(18)
            }
            .accessibilityIdentifier("assistant.review-scroll")
            // 66: a request on its way or its preview comes into view.
            .onChange(of:claude.request.phase){_,phase in reveal(phase,proxy:proxy)}
            }
            .scrollDismissesKeyboard(.interactively).background(detent == .large ? Color.ink:Color.clear).navigationTitle("Claude").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){closeEditor()}}}
            .sheet(isPresented:$showClaudeSetup,onDismiss:{claude.refresh();if claude.ready{claude.needsConnection=false}}){ClaudeSetupSheet{showClaudeSetup=false}}
        }.tint(.mint)
        .presentationDetents([.medium,.large],selection:$detent)
        .onChange(of:focused){_,value in if value{grow()}}
        .onChange(of:proposal==nil && songEditPlan==nil){_,none in if !none{grow()}}
        .aiConsent(claude.request,offline:offlineEdit)
        .sheet(isPresented:$showExamples){AssistantExamplesView(language:language,wholeSong:{text in showExamples=false;Task{@MainActor in try? await Task.sleep(for:.milliseconds(450));session.openWholeSong(text)}}){text,claudeExample in input=text;if claudeExample{mode = .claude};showExamples=false}}
        .modifier(SheetMessageAlert(session:session))
        .onChange(of:error){_,value in if value != nil{Luz.Haptics.error()}}
        .onChange(of:mode){_,_ in resetReview()}
        .onChange(of:language){_,_ in resetReview()}
        .onChange(of:phase){_,p in if p == .active{claude.refresh()}} // 84: a request goes on when the app is left (`ClaudeTransport.exchange`)
        .onDisappear{claude.request.cancel();session.endHarmonyPreview()}
        .onAppear{appear()}
        .task(id:"\(session.project.revision)|\(session.section.id)"){await updateQuickExamples()}
    }
    /// 66 · The quick commands offer only what this iPhone does (free, no Claude needed). Each
    /// example is tried on the song off the main thread, once per change of the song or part.
    private func updateQuickExamples()async{
        let project=session.project,section=session.section.id,russian=AssistantExampleLanguage.interface.hasPrefix("ru")
        let examples=await Task.detached(priority:.utility){AssistantQuickCommands.examples(russian:russian,project:project,selectedSectionID:section)}.value
        guard !Task.isCancelled else{return}
        quickExamples=examples
    }
    private var sectionLine:some View {
        VStack(alignment:.leading,spacing:6){
            HStack{Text(session.section.name).fontWeight(.medium);Spacer();Text("\(session.section.length/barTicks) bars · \(Int(session.project.bpm)) BPM").font(.caption.monospaced()).foregroundStyle(Color.muted);engineLabel}
            Text(LocalizedStringKey(session.audio.playing ? "PLAYING":"STOPPED")).font(.caption.monospaced()).foregroundStyle(Color.muted)
                .accessibilityValue(LocalizedStringKey(session.harmonyPreview ? "Preview":"Original")).accessibilityIdentifier("assistant.preview-state")
        }
    }
    /// Who answers what is on screen. 66: sentence case like every header ("Claude", "On this iPhone").
    private var engineLabel:some View {
        CapsuleLabel(text:claude.answeredByClaude && claude.request.phase == .ready ? "Claude":AIStrings.t(ClaudeDisclosure.onDevice),color:.mint)
            .accessibilityIdentifier("assistant.engine")
    }
    @ViewBuilder private var starters:some View {
        Button { session.openTrackBuilder(idea:input) } label: {
            Label("Build a track",systemImage:"slider.horizontal.3")
        }.buttonStyle(StudioActionStyle(prominent:false)).disabled(busy)
        SongFormTemplateMenu{template in useTemplate(template)}.disabled(busy)
        if session.project.arrangementRecipe != nil {
            Button("Edit saved arrangement as a copy") { TrackBuilderView.openSavedArrangement(in: session) }
                .disabled(busy)
                .accessibilityIdentifier("assistant.edit-saved-arrangement")
        }
    }
    @ViewBuilder private var inputArea:some View {
        TextEditor(text:$input).focused($focused).frame(height:110).scrollContentBackground(.hidden).padding(8).modifier(StudioSurface()).overlay(alignment:.topLeading){if input.isEmpty && !focused{Text(LocalizedStringKey(mode == .claude ? "Try: make the chorus sadder":"Try: Tempo 110")).font(.subheadline).foregroundStyle(Color.muted).padding(16).allowsHitTesting(false).accessibilityHidden(true)}}.accessibilityLabel("Command").accessibilityIdentifier("assistant.input")
            .onChange(of:input){_,value in inputChanged(value)}
        // U69: hints from what you asked before and phrases the assistant understands.
        // 65: it stays while a long request is typed (it used to vanish at 40 characters or when nothing matched).
        if proposal==nil,songEditPlan==nil{QueryHintsRow(hints:assistantHints,identifier:"assistant.hint"){pickHint($0)}}
    }
    @ViewBuilder private var errorBlock:some View {
        if let error{
            Text(LocalizedStringKey(error)).font(.callout).foregroundStyle(Color.record).luzShake(error).transition(Luz.Transition.pop(reduceMotion)).accessibilityIdentifier("assistant.error")
            // Musician feedback: when the wording is not understood, a table is one tap away.
            if SongFormBrief.recognizes(input) {
                Button("Fill in the parts as a table") {
                    var brief = TrackBrief()
                    brief.songForm = SongFormBrief.starter(keyRoot: brief.root, minor: brief.minor)
                    session.openTrackBuilder(idea: "", suggestion: brief)
                }.frame(minHeight:44).accessibilityIdentifier("assistant.table")
                // 84: in Commands mode there is no Claude card to offer the composer on this iPhone, so it stands here.
                if composeHere,!claude.needsConnection {
                    Button("Compose on this iPhone"){session.openComposer(idea:input,offline:true)}.frame(minHeight:44).accessibilityIdentifier("assistant.compose-here")
                }
            }
            if error==SketchError.requiresEmpty.localizedDescription{Button("Create an empty project"){session.endHarmonyPreview();session.sheet = .newProject}.frame(minHeight:44).accessibilityIdentifier("assistant.sketch.empty-project")}
            if Arrangement.harmony(session.project,section:session.section).isEmpty{
                Button("Try a chord progression"){useProgressionExample()}.frame(minHeight:44).accessibilityIdentifier("assistant.empty-harmony-example")
            }
        }
        if ambiguous {VStack(spacing:8){Button("Stretch chords evenly"){generate(.stretch)};Button("Repeat, one bar per chord"){generate(.repeatBars)}}.buttonStyle(StudioActionStyle(prominent:false)).frame(maxWidth:.infinity)}
    }
    /// 59: the card when Claude isn't connected, then Claude's preview (Listen → Apply → Try again).
    @ViewBuilder private var claudeBlock:some View {
        if claude.needsConnection {
            ClaudeConnectCard(offlineTitle:connectOffline?.title,settings:{focused=false;showClaudeSetup=true},offline:connectOffline?.action)
                .transition(Luz.Transition.rise(reduceMotion))
        }
        AIResultPanel(session:session,request:claude.request,offline:offlineEdit,
                      apply:{variant in applyClaude(variant)},listen:{variant in listenClaude(variant)},details:instrumentChips,scope:claude.bars)
            .id(Self.resultAnchor)
            .transition(Luz.Transition.rise(reduceMotion))
    }
    /// 59: "Instruments" in the edit's review: a chip per track whose instrument the edit chooses,
    /// to swap or remove (BUILD59_DESIGN §6).
    private var instrumentChips:AnyView? {
        let actions=claude.editActions
        guard actions.contains(where:\.isInstrument),let base=claude.request.preview?.baseRevision,base==session.project.revision else{return nil}
        return AnyView(InstrumentChangeChips(session:session,source:session.project,actions:actions){edited in claude.revise(edited)})
    }
    /// The offline builder for a new song it can read, while Claude isn't connected.
    private var offlineBuilder:(()->Void)? {
        guard let brief=offlineBrief else{return nil}
        return {session.openTrackBuilder(idea:input,suggestion:brief)}
    }
    /// The card's version on this iPhone: the offline builder for a new song (84: or the offline composer, when the builder
    /// can't read the words); 65: for a bar edit, the edit this iPhone found in the words (the card stays the answer, as in
    /// 59; the musician chooses).
    private var connectOffline:(title:LocalizedStringKey,action:()->Void)? {
        if let offlineBuilder{return ("Build it on this iPhone",offlineBuilder)}
        if composeHere{return ("Compose on this iPhone",{session.openComposer(idea:input,offline:true)})}
        guard claude.bars != nil else{return nil}
        return ("Do it on this iPhone",{error=claude.editPreparedOnThisIPhone()})
    }
    /// "Do it on this iPhone" for a bar edit (the words this iPhone knows).
    private var offlineEdit:(()->Void)? {
        guard claude.bars != nil else{return nil}
        return {editOnThisIPhone()}
    }
    @ViewBuilder private var reviews:some View {
        if let proposal,let candidate,let proposalSource{review(proposal,source:proposalSource,candidate:candidate).transition(Luz.Transition.rise(reduceMotion))}
        if songEditPlan==nil,proposal==nil,let log=session.project.editLog,!log.isEmpty{
            // I41: recent phrase edits of this project; tap one to reuse it.
            VStack(alignment:.leading,spacing:6){
                SmallHeading(text:"RECENT EDITS")
                ForEach(Array(log.suffix(5).reversed().enumerated()),id:\.offset){_,text in
                    Button{input=text}label:{Text(verbatim:text).font(.caption).lineLimit(2).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}
                        .buttonStyle(StudioQuietButtonStyle())
                }
            }.accessibilityIdentifier("assistant.recent-edits")
        }
        if let songEditPlan,let songEditSource{
            SongEditReview(session:session,plan:songEditPlan,source:songEditSource,candidate:songEditCandidate,
                           choose:{reviewSongEdit(songEditPlan.choosing($0),source:songEditSource)},
                           recalculate:{generate()},apply:{applySongEdit(songEditPlan)},discard:{clearSongEdit()},
                           askClaude:mode == .claude ? {askClaudeInstead()}:nil)
                .transition(Luz.Transition.rise(reduceMotion))
        }
    }
    /// 66: typing and the long reviews take the whole height.
    private func grow(){
        guard detent != .large else{return}
        withAnimation(reduceMotion ? nil:Luz.Motion.snap){detent = .large}
    }
    /// 66: a preview that changes the song shows at half height, so the bars outlined on the grid
    /// say what it changes; the working card and the result card scroll into view either way.
    private func reveal(_ phase:AIRequest.Phase,proxy:ScrollViewProxy){
        guard phase == .working || phase == .ready else{return}
        if phase == .ready,claude.request.preview?.variants.first?.candidate != nil,detent != .medium{
            withAnimation(reduceMotion ? nil:Luz.Motion.snap){detent = .medium}
        }
        withAnimation(reduceMotion ? nil:Luz.Motion.snap){proxy.scrollTo(Self.resultAnchor,anchor:.top)}
    }
    private func appear(){
        claude.refresh()
        guard let i=ProcessInfo.processInfo.arguments.firstIndex(of:"--screen"),ProcessInfo.processInfo.arguments.count>i+1 else{return}
        let target=ProcessInfo.processInfo.arguments[i+1]
        if target=="assistant-proposal"{input="Tempo 110; Chorus 8 bars: Am F C G each 2 bars";generate()}
        else if target=="assistant-song-edit"{input=Locale.preferredLanguages.first?.hasPrefix("ru")==true ? "Бас и аккорды оставь. Убери бочку в первых двух тактах и добавь короткую сбивку перед первым припевом.":"Keep the bass and chords. Remove the kick in the first two bars and add a short fill before the first chorus.";generate()}
        else if target=="assistant-song-proposal"{input="Song: Tempo 108; Key D minor; Intro 4 bars: Dm Gm A Dm; Chorus 8 bars: Dm Gm C F each 2 bars";generate()}
    }
    private func inputChanged(_ value:String){
        if value.count>MusicianWords.limit{input=String(value.prefix(MusicianWords.limit))}
        if value != generatedInput{proposal=nil;candidate=nil;proposalSource=nil;clearSongEdit();claude.reset();offlineBrief=nil;composeHere=false}
        session.endHarmonyPreview()
    }
    private func useProgressionExample(){
        let bars=session.section.length/barTicks
        guard let starter=try? ProjectTemplates.make(name:"Example",bpm:session.project.bpm,root:session.project.keyRoot,minor:session.project.minor,bars:bars,template:.starter)else{return}
        let symbols=starter.patterns[0].chords.map{ $0.chord.symbol }.joined(separator:" ")
        mode = .commands
        input="\(bars) "+(language.hasPrefix("ru") ? "такта: ":"bars: ")+symbols
        focused=false
    }
    private var languageControl:some View {
        languageSelector($language,title:"Examples language",identifier:"assistant.language.")
    }
    /// Examples and the language they are written in. Commands are typed (no voice input).
    @ViewBuilder private var examplesToolbar:some View {
        if dynamicType.isAccessibilitySize {
            VStack(alignment:.leading,spacing:12){
                examplesButton
                examplesLanguage
            }
        }else{
            HStack{examplesButton;Spacer();examplesLanguage}
        }
    }
    private var examplesButton:some View {
        Button("Examples"){focused=false;showExamples=true}.frame(minHeight:44).accessibilityIdentifier("assistant.examples")
    }
    private var examplesLanguage:some View {
        VStack(alignment:.leading,spacing:2){
            Text("Examples language").font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            languageControl
        }
    }
    private func languageSelector(_ selection:Binding<String>,title:LocalizedStringKey,identifier:String)->some View {
        HStack(spacing:3){
            ForEach(["ru-RU","en-US"],id:\.self){code in
                Button{selection.wrappedValue=code}label:{
                    Text(verbatim:String(code.prefix(2)).uppercased()).font(.caption.weight(.semibold))
                        .frame(minWidth:44,minHeight:44)
                        .foregroundStyle(selection.wrappedValue==code ? Color.ink:Color.muted)
                        .background(selection.wrappedValue==code ? Color.mint:Color.clear,in:RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
                }.buttonStyle(StudioQuietButtonStyle())
                    .accessibilityIdentifier(identifier+String(code.prefix(2)))
                    .accessibilityAddTraits(selection.wrappedValue==code ? .isSelected:[])
            }
        }.padding(3).modifier(StudioSurface()).accessibilityElement(children:.contain).accessibilityLabel(title)
    }
    func review(_ proposal:AssistantProposal,source:Project,candidate:Project)->some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                SmallHeading(text:"PROPOSAL")
                Spacer()
                // U19: who built this proposal: the rules on this iPhone (Claude answers in its own preview).
                // 66: said as every result made here is, "On this iPhone".
                CapsuleLabel(text:AIStrings.t(ClaudeDisclosure.onDevice),color:.mint)
                    .accessibilityIdentifier("assistant.engine-badge")
            }
            AssistantWhy(rationale:AssistantRationale.explain(proposal,project:source),
                         canVary:AssistantVariation.canVary(proposal),boldness:$boldness){anotherWay(proposal,source:source)}
            if proposal.operations.contains(where:{$0.type == .arrangeSong}){
                Text("Creates form and chords. Existing drum and melody parts are reused; new parts are not generated.").font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("assistant.composition-scope")
                if reusedPartsContainEmptySections(proposal,source:source,role:.drums){Label("Source sections without drum notes stay empty. Add a beat in Jam.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("assistant.empty-drums")}
                if reusedPartsContainEmptySections(proposal,source:source,role:.melody){Label("Source sections without melody notes stay empty. Add notes or record a melody.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("assistant.empty-melody")}
                formComparison(source:source,candidate:candidate)
            }
            if let plan=proposal.operations.first(where:{$0.type == .generateSketch})?.sketch{
                sketchReview(plan,candidate:candidate)
                if source.sections != candidate.sections{formComparison(source:source,candidate:candidate)}
            }
            ForEach(Array(proposal.operations.enumerated()),id:\.offset){_,op in Text(summary(op,scope:proposal.scopeSectionID,source:source,candidate:candidate)).padding(12).frame(maxWidth:.infinity,alignment:.leading).modifier(StudioSurface())}
            AssistantHarmonyReview(proposal:proposal,source:source,candidate:candidate)
            if !proposal.assumptions.isEmpty{SmallHeading(text:"ASSUMPTIONS");ForEach(proposal.assumptions,id:\.self){Text($0).font(.caption).foregroundStyle(Color.muted)}}
            ForEach(proposal.warnings,id:\.self){Label($0,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(Color.studioText)}
            // U5: the same Listen → Apply → Discard block as every proposal screen.
            ABAuditionBar(playing:session.harmonyPreview ? previewB:nil,
                          playA:{previewB=false;session.previewAssistant(source,wholeSong:proposal.changesWholeSong,sectionID:proposal.scopeSectionID)},
                          playB:{previewB=true;session.previewAssistant(candidate,wholeSong:proposal.changesWholeSong,sectionID:proposal.scopeSectionID)},
                          stop:{session.stopPreview()},
                          apply:{apply(proposal)},
                          discard:{resetReview()})
        }
        // 64: the proposal's recorded kit decodes before Listen, so its first bar plays it.
        .task(id:Set(candidate.tracks.compactMap(\.studioSound))){await session.warmPreviewInstruments(for:candidate)}
    }
    /// U19: the same request answered another way, as careful or as bold as the slider says.
    private func anotherWay(_ current:AssistantProposal,source:Project){
        variationAttempt+=1
        do{
            let next=try AssistantVariation.vary(current,project:source,boldness:boldness,attempt:variationAttempt)
            session.endHarmonyPreview()
            candidate=try next.candidate(for:source);proposal=next;error=nil
            Luz.Haptics.selection()
        }catch{self.error=error.localizedDescription}
    }
    private func reusedPartsContainEmptySections(_ proposal:AssistantProposal,source:Project,role:TrackRole)->Bool {
        let parts=proposal.operations.filter{$0.type == .arrangeSong}.flatMap{$0.sections ?? []}
        guard !parts.isEmpty else{return false}
        return parts.contains{part in
            guard let section=source.sections.first(where:{$0.id==part.sourceSectionID})else{return false}
            return source.tracks.filter{$0.role==role}.allSatisfy{track in
                let material=Arrangement.materialize(source,track:track,section:section)
                return role == .drums ? material.drums.isEmpty:(material.notes ?? []).isEmpty
            }
        }
    }
    func formComparison(source:Project,candidate:Project)->some View {VStack(alignment:.leading,spacing:10){
        SmallHeading(text:"ORIGINAL FORM")
        SongFormOverview(sections: source.sections)
        SongFormLegend(sections: source.sections)
        SmallHeading(text:"PROPOSED FORM")
        SongFormOverview(sections: candidate.sections)
        SongFormLegend(sections: candidate.sections)
    }.padding(12).modifier(StudioSurface()).accessibilityIdentifier("assistant.form-review")}
    func summary(_ op:AssistantOperation,scope:UUID,source:Project,candidate:Project)->String {
        let scopeName=source.sections.first{$0.id==scope}?.name ?? ""
        let section=candidate.sections.first{$0.id==op.sectionID}?.name ?? scopeName
        switch op.type {
        case .setTempo:return "\(Int(op.bpm ?? 120)) BPM"
        case .setKey:
            let root=op.root ?? candidate.keyRoot,minor=op.minor ?? candidate.minor
            return NSLocalizedString("Key",comment:"")+": "+MusicalNotation.pitchClassName(root,keyRoot:root,minor:minor,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic)+" "+NSLocalizedString(minor ? "minor":"major",comment:"Key mode")
        case .renameSection:return (source.sections.first{$0.id==op.sectionID}?.name ?? scopeName)+" → "+(op.name ?? "")
        case .resizeSection:return section+": \(op.bars ?? 4) "+NSLocalizedString("bars",comment:"")
        case .setProgression:return section+" · "+zip(op.chords ?? [],op.durations ?? []).map{"\(chordLabel($0,project:candidate)) (\($1))"}.joined(separator:" · ")+" "+NSLocalizedString("bars per chord",comment:"")
        case .arrangeSong:return (op.sections ?? []).map{part in
            let sourceName=source.sections.first{$0.id==part.sourceSectionID}?.name ?? ""
            return part.name+" · \(part.bars) "+NSLocalizedString("bars",comment:"")+" · "+zip(part.chords,part.durations).map{"\(chordLabel($0,project:candidate)) (\($1))"}.joined(separator:" · ")+"\n"+NSLocalizedString("Rhythm and melody source",comment:"Assistant")+": "+sourceName
        }.joined(separator:"\n\n")
        case .generateSketch:
            guard let plan=op.sketch else{return ""}
            let key=MusicalNotation.pitchClassName(plan.root,keyRoot:plan.root,minor:plan.minor,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic)
            return NSLocalizedString(plan.style.title,comment:"Sketch style")+" · \(plan.bars) "+NSLocalizedString("bars",comment:"")+" · "+plan.bpm.formatted(.number.precision(.significantDigits(1...15)))+" BPM · "+key+" "+NSLocalizedString(plan.minor ? "minor":"major",comment:"Key mode")+" · "+NSLocalizedString("Seed",comment:"Sketch variation")+" \(plan.seed)"
        case .styleHarmony,.styleSong:return (op.type == .styleSong ? NSLocalizedString("Whole song",comment:"Assistant"):section)+" · "+NSLocalizedString(HarmonyStyle(rawValue:op.style ?? "")?.title ?? "Harmony",comment:"Assistant")
        }
    }
    private func sketchReview(_ plan:SketchPlan,candidate:Project)->some View {
        let chords=candidate.patterns.reduce(0){$0+$1.chords.count}
        let drums=candidate.patterns.reduce(0){$0+$1.drums.count}
        let notes=Compiler.notes(candidate)
        let bass=notes.filter{candidate.tracks[$0.track].role == .bass}.count
        let melody=notes.filter{candidate.tracks[$0.track].role == .melody}.count
        return VStack(alignment:.leading,spacing:10){
            SmallHeading(text:"NEW EDITABLE SKETCH")
            Text("Composed on this iPhone from the style and seed: new chords, drums, root bass and melody.")
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("assistant.sketch.provenance")
            Text(String(format:NSLocalizedString("%d chords · %d drum hits · %d bass notes · %d melody notes",comment:"Actual sketch score"),chords,drums,bass,melody))
                .font(.caption.monospaced()).fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("assistant.sketch.parts")
                .accessibilityValue(Text(verbatim:sketchDiagnostics(plan:plan,chords:chords,drums:drums,bass:bass,melody:melody)))
            Text(verbatim:candidate.patterns.flatMap(\.chords).enumerated().map{index,event in String(index+1)+" "+chordLabel(event.chord,project:candidate)}.joined(separator:" · "))
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.harmony).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("assistant.sketch.chords")
        }.padding(12).modifier(StudioSurface())
    }
    private func sketchDiagnostics(plan:SketchPlan,chords:Int,drums:Int,bass:Int,melody:Int)->String {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting")else{return ""}
        // The sketch's parameters come from the words, read on this iPhone; no model is involved.
        let facts:[String:Any]=["style":plan.style.rawValue,"bpm":plan.bpm,"root":plan.root,"minor":plan.minor,"bars":plan.bars,"seed":Int(plan.seed),"chords":chords,"drums":drums,"bass":bass,"melody":melody,"modelInterpretedParameters":false]
        guard let data=try? JSONSerialization.data(withJSONObject:facts,options:.sortedKeys)else{return ""}
        return String(decoding:data,as:UTF8.self)
    }
    private func chordLabel(_ chord:Chord,project:Project)->String {
        MusicalNotation.chordSymbol(chord,keyRoot:project.keyRoot,minor:project.minor,spelling:PitchSpelling(rawValue:pitchSpelling) ?? .automatic)
    }

    // MARK: Asking

    /// Exact commands on this iPhone first (free); edits, mix words and new songs to Claude (59).
    func generate(_ distribution:ChordDistribution?=nil){
        rememberPrompt(input)
        focused=false;session.endHarmonyPreview();ambiguous=false;generatedInput=input
        proposal=nil;candidate=nil;proposalSource=nil;clearSongEdit();error=nil;offlineBrief=nil;composeHere=false
        claude.reset();claude.refresh()
        let snapshot=session.project,scope=session.section.id
        let route:AssistantRoute = distribution != nil ? .command:AssistantRoute.route(input,project:snapshot,selectedSectionID:scope)
        if mode == .commands && route.usesClaude{answerWithCommands(route,snapshot:snapshot,scope:scope);return}
        switch route {
        case .command:proposeLocally(distribution,snapshot:snapshot,scope:scope)
        case .transpose(let semitones):transpose(semitones,snapshot:snapshot)
        case .localEdit:reviewSongEdit(SongEditParser.plan(input,project:snapshot,selectedSectionID:scope),source:snapshot)
        case .offlineBuilder:openOfflineBuilder()
        case .claudeEdit(let bars):askClaudeToEdit(bars,snapshot:snapshot,scope:scope)
        case .claudeMix:claude.mix(input,project:snapshot)
        case .composer:compose()
        }
    }
    private func proposeLocally(_ distribution:ChordDistribution?,snapshot:Project,scope:UUID){
        do{let p=try AssistantEngine.propose(input,project:snapshot,sectionID:scope,distribution:distribution);candidate=try p.candidate(for:snapshot);proposalSource=snapshot;proposal=p}
        catch{if case AssistantError.ambiguous=error{ambiguous=true};self.error=error.localizedDescription}
    }
    /// Commands only: what this iPhone can do with the words, or why it can't.
    private func answerWithCommands(_ route:AssistantRoute,snapshot:Project,scope:UUID){
        // 65: the bar edit this iPhone can do comes first (instruments for these bars, a key, drums left out):
        // the parser's plan alone made only «Убрать Барабаны · такт 4» of the ambient request.
        if case .claudeEdit(let bars)=route,claude.editOnThisIPhone(input,project:snapshot,bars:bars)==nil{return}
        // 84: a new song: the builder when it reads the words, else the composer on this iPhone with them (it was "Use a supported command").
        if case .composer=route{
            do{if let brief=try TrackBrief.offlineCreationRequest(input,seed:.random(in:1...9_999)){session.openTrackBuilder(idea:input,suggestion:brief);return}}
            catch{
                // Parts with bars or chords the builder can't play ("part B 80 bars"): the reason and the table, and the composer beside them.
                if SongFormBrief.recognizes(input){self.error=error.localizedDescription;composeHere=true;return}
            }
            session.openComposer(idea:input,offline:true)
            return
        }
        if SongEditParser.intent(input,project:snapshot) == .edit{reviewSongEdit(SongEditParser.plan(input,project:snapshot,selectedSectionID:scope),source:snapshot);return}
        if case .claudeMix=route,MixWordsTask.offlinePlan(.init(text:input,project:snapshot,language:ClaudeRunner.language)) != nil{claude.mix(input,project:snapshot);return}
        proposeLocally(nil,snapshot:snapshot,scope:scope)
    }
    private func transpose(_ semitones:Int,snapshot:Project){
        do{
            let result=try MusicalEditing.transpose(snapshot,semitones:semitones)
            let row=String(format:NSLocalizedString("The whole song moves %+lld semitones.",comment:"Assistant transpose"),Int64(semitones))
            claude.showLocal(result.candidate,rows:[row],explanation:NSLocalizedString("Done on this iPhone from your words.",comment:"Bar edit"),base:snapshot.revision)
        }catch{self.error=error.localizedDescription}
    }
    private func openOfflineBuilder(){
        do{var fresh=TrackBrief(); fresh.seed = .random(in:1...9_999)
            session.openTrackBuilder(idea:input,suggestion:try fresh.suggesting(input))}
        catch{self.error=error.localizedDescription}
    }
    private func askClaudeToEdit(_ bars:ClosedRange<Int>,snapshot:Project,scope:UUID){
        guard claude.ready else {
            claude.needsConnection=true
            // 65: the edit this iPhone can make of the words (instruments, a key, drums left out, note edits)
            // is the card's "Do it on this iPhone"; it is not shown in place of the card.
            if claude.prepareOnThisIPhone(input,project:snapshot,bars:bars){return}
            // What the parser on this iPhone made of the words, and what it couldn't do.
            if SongEditParser.intent(input,project:snapshot) == .edit{reviewSongEdit(SongEditParser.plan(input,project:snapshot,selectedSectionID:scope),source:snapshot)}
            return
        }
        claude.edit(input,project:snapshot,bars:bars)
    }
    /// A new song: the Claude composer with these words; without Claude, the card (and the
    /// offline builder when it reads them, 84: else the composer on this iPhone).
    private func compose(){
        guard claude.ready else {
            do{offlineBrief=try TrackBrief.offlineCreationRequest(input)}
            catch{if SongFormBrief.recognizes(input){self.error=error.localizedDescription}}
            composeHere=offlineBrief==nil
            claude.needsConnection=true
            return
        }
        session.openComposer(idea:input)
    }
    /// 65: when this iPhone can't do it either, Claude's card stays (Retry) and the reason shows under the field.
    private func editOnThisIPhone(){
        error=claude.editOnThisIPhone()
    }
    /// 65: "Ask Claude" under a review that would change nothing.
    private func askClaudeInstead(){
        let snapshot=session.project,scope=session.section.id
        clearSongEdit();error=nil;claude.reset();claude.refresh()
        guard claude.ready else{claude.needsConnection=true;return}
        claude.edit(input,project:snapshot,bars:AssistantRoute.bars(for:input,project:snapshot,selectedSectionID:scope))
    }
    private func listenClaude(_ variant:AIVariant){
        guard let candidate=variant.candidate else{return}
        if let bars=claude.bars{GeneratorPreview.play(candidate,bars:bars,session:session)}
        else{WordsTools.listen(candidate,session:session)}
    }
    private func applyClaude(_ variant:AIVariant)->Bool{
        if !claude.mixActions.isEmpty {
            // The previewed candidate itself, on the revision it was made from (not the actions worked out again).
            guard let candidate=variant.candidate,let base=claude.request.preview?.baseRevision,
                  session.applyMixCandidate(candidate,actions:claude.mixActions,base:base,toast:NSLocalizedString("Mix changed",comment:"Mix words"))else{return false}
        } else {
            guard let candidate=variant.candidate,let base=claude.request.preview?.baseRevision,
                  session.applyAI(candidate,base:base,toast:NSLocalizedString("Changed: one Undo brings it back",comment:"Assistant"))else{return false}
        }
        if let bars=claude.bars,let part=session.project.sections.first(where:{$0.start<=bars.lowerBound*barTicks && bars.lowerBound*barTicks<$0.start+$0.length}){session.select(part)}
        closeEditor()
        return true
    }
    private func resetReview(){
        session.endHarmonyPreview();proposal=nil;candidate=nil;proposalSource=nil;clearSongEdit();error=nil;offlineBrief=nil;composeHere=false;claude.reset()
    }
    /// I31: a whole-song form built from the current sections, reviewed before applying.
    private func useTemplate(_ template:SongFormTemplate){
        resetReview()
        let snapshot=session.project
        do{let p=try template.proposal(for:snapshot);candidate=try p.candidate(for:snapshot);proposalSource=snapshot;proposal=p}
        catch{self.error=error.localizedDescription}
    }
    private var assistantHints:[String]{
        let history=(session.project.editLog ?? [])+recentPrompts
        let examples=quickExamples
        let matching=QuerySuggestions.top(input,history:history,examples:examples)
        // 65: when nothing matches the words typed, the exact commands are still offered (never the words themselves).
        guard matching.isEmpty else{return matching}
        let typed=input.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return QuerySuggestions.top("",history:history,examples:examples,limit:QuerySuggestions.limit+1).filter{$0.lowercased() != typed}.prefix(QuerySuggestions.limit).map{$0}
    }
    /// A hint completes a few typed words; after a longer request it is added on, so the request is kept.
    private func pickHint(_ hint:String){
        let typed=input.trimmingCharacters(in:.whitespacesAndNewlines)
        if typed.count<40 || hint.lowercased().hasPrefix(typed.lowercased()){input=hint;return}
        input=typed+(".!?".contains(typed.last ?? ".") ? " ":". ")+hint
    }
    private func rememberPrompt(_ text:String){
        let prompt=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !prompt.isEmpty,prompt.count<=120 else{return}
        let list=Array((recentPrompts.filter{$0.lowercased() != prompt.lowercased()}+[prompt]).suffix(20))
        if let data=try? JSONEncoder().encode(list){recentPromptsRaw=String(decoding:data,as:UTF8.self)}
    }
    private func clearSongEdit(){songEditPlan=nil;songEditCandidate=nil;songEditSource=nil}
    private func reviewSongEdit(_ plan:SongEditPlan,source:Project){
        session.endHarmonyPreview()
        songEditPlan=plan;songEditSource=source;songEditCandidate=nil
        guard plan.isApplicable else{return}
        do{songEditCandidate=try SongEditor.apply(plan,to:source)}
        catch{self.error=error.localizedDescription;songEditPlan=nil;songEditSource=nil}
    }
    private func applySongEdit(_ plan:SongEditPlan){
        guard session.project.id==plan.projectID,session.project.revision==plan.baseRevision else{self.error=SongEditError.stale.localizedDescription;return}
        session.endHarmonyPreview();session.finishTake();let revision=session.project.revision
        session.edit{$0=try SongEditor.applyLogged(plan,to:$0)}
        guard session.project.revision>revision else{return}
        let firstBar=plan.operations.flatMap{$0.kind == .fill ? [$0.bars.upperBound-1]:$0.editedBars}.min() ?? 0
        if let section=session.project.sections.first(where:{$0.start<=firstBar*barTicks && $0.start+$0.length>firstBar*barTicks}){session.select(section)}
        closeEditor()
    }
    private func closeEditor(){
        // Studio owns this editor's presentation. After changing mode or
        // removing a proposal, the environment dismiss action can leave the
        // Assistant covering Grid; close the authoritative presentation item.
        session.sheet=nil
    }
    func apply(_ proposal:AssistantProposal){
        do{_ = try proposal.candidate(for:session.project)}catch{self.error=error.localizedDescription;return}
        session.endHarmonyPreview();session.finishTake();let revision=session.project.revision
        session.edit{try proposal.apply(to:&$0)}
        if session.project.revision>revision{
            if let section=session.project.sections.first(where:{$0.id==proposal.scopeSectionID}){session.select(section)}
            if let plan=proposal.operations.first(where:{$0.type == .generateSketch})?.sketch{session.adoptGeneratedSketchLoop(bars:plan.bars)}
            closeEditor()
        }
    }
}


/// Read the exact proposal snapshots, including clip offsets/repeats, rather
/// than consulting a project that may change through MIDI while review is open.
private struct AssistantHarmonyReview:View {
    let proposal:AssistantProposal
    let source:Project
    let candidate:Project
    private var sections:[MusicDomain.Section] {
        let wholeSong=proposal.operations.contains{$0.type == .styleSong}
        let selected=Set(proposal.operations.filter{$0.type == .styleHarmony}.compactMap(\.sectionID))
        return source.sections.filter{selected.contains($0.id) || (wholeSong && !Arrangement.harmony(source,section:$0).isEmpty)}
    }
    var body:some View {
        if !sections.isEmpty {
            VStack(alignment:.leading,spacing:14){
                SmallHeading(text:"ORIGINAL → PROPOSAL").accessibilityIdentifier("assistant.harmony.heading")
                ForEach(Array(sections.enumerated()),id:\.offset){index,section in
                    if let proposed=candidate.sections.first(where:{$0.id==section.id}) {
                        AssistantHarmonySectionReview(section:section,proposed:proposed,
                            before:Arrangement.harmony(source,section:section),
                            after:Arrangement.harmony(candidate,section:proposed),
                            originalScale:scale(source),proposedScale:scale(candidate),
                            originalKeyRoot:source.keyRoot,originalMinor:source.minor,
                            proposedKeyRoot:candidate.keyRoot,proposedMinor:candidate.minor,index:index)
                    }
                }
            }
        }
    }
    private func scale(_ project:Project)->Set<Int>{
        Set((project.minor ? [0,2,3,5,7,8,10]:[0,2,4,5,7,9,11]).map{($0+project.keyRoot)%12})
    }
}

private struct AssistantHarmonySectionReview:View {
    let section:MusicDomain.Section
    let proposed:MusicDomain.Section
    let before:[ChordEvent]
    let after:[ChordEvent]
    let originalScale:Set<Int>
    let proposedScale:Set<Int>
    let originalKeyRoot:Int
    let originalMinor:Bool
    let proposedKeyRoot:Int
    let proposedMinor:Bool
    let index:Int
    @Environment(\.dynamicTypeSize) private var dynamicType
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text(verbatim:section.name==proposed.name ? section.name:section.name+" → "+proposed.name)
                .font(.headline).fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("assistant.harmony.section.\(index)")
            if dynamicType.isAccessibilitySize {
                original
                proposal
            }else{
                HStack(alignment:.top,spacing:14){original;proposal}
            }
        }.padding(12).modifier(StudioSurface())
    }
    private var original:some View {
        AssistantHarmonyColumn(title:"A · Original",events:before,scale:originalScale,keyRoot:originalKeyRoot,minor:originalMinor,sectionStart:section.start,identifier:"assistant.harmony.before.\(index)",color:.studioText)
    }
    private var proposal:some View {
        AssistantHarmonyColumn(title:"B · Proposal",events:after,scale:proposedScale,keyRoot:proposedKeyRoot,minor:proposedMinor,sectionStart:proposed.start,identifier:"assistant.harmony.after.\(index)",color:.harmony)
    }
}

private struct AssistantHarmonyColumn:View {
    let title:String
    let events:[ChordEvent]
    let scale:Set<Int>
    let keyRoot:Int
    let minor:Bool
    let sectionStart:Int
    let identifier:String
    let color:Color
    @AppStorage("studio.pitchSpelling") private var pitchSpelling=PitchSpelling.automatic.rawValue
    @AppStorage("studio.showDegrees") private var showDegrees=false
    private var spelling:PitchSpelling {PitchSpelling(rawValue:pitchSpelling) ?? .automatic}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text(LocalizedStringKey(title)).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
            if events.isEmpty{Text("No chords in this section.").font(.caption).foregroundStyle(Color.muted)}
            ForEach(Array(events.enumerated()),id:\.offset){index,event in
                VStack(alignment:.leading,spacing:5){
                    Text(verbatim:MusicalNotation.chordSymbol(event.chord,keyRoot:keyRoot,minor:minor,spelling:spelling)).font(.system(.title3,weight:.semibold)).foregroundStyle(color)
                        .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier(identifier+".\(index)")
                    if showDegrees {Text(verbatim:MusicalNotation.degreeSymbol(event.chord,keyRoot:keyRoot,minor:minor)).font(.caption).foregroundStyle(Color.muted)}
                    Text(verbatim:timing(event)).font(.caption.monospaced()).foregroundStyle(Color.muted)
                        .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier(identifier+".\(index).timing")
                    Text(verbatim:MusicalNotation.chordNoteNames(event.chord,keyRoot:keyRoot,minor:minor,spelling:spelling).joined(separator:" · "))
                        .font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    if event.chord.notes.contains(where:{!scale.contains($0%12)}){
                        Label("Contains chromatic notes",systemImage:"circle.lefthalf.filled")
                            .font(.caption2).foregroundStyle(Color.harmony).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func timing(_ event:ChordEvent)->String {
        let position=MusicalPosition(tick:sectionStart+event.tick).description
        let beats=(Double(event.duration)/Double(ppq)).formatted(.number.precision(.fractionLength(0...3)))
        return String(format:NSLocalizedString("Bar %@ · %@ beats",comment:"Assistant harmony event timing"),position,beats)
    }
}

/// The language the examples start in: the one the interface is shown in ("ru-RU" or "en-US", as the switch above them).
enum AssistantExampleLanguage {
    static var interface:String{Locale.current.language.languageCode?.identifier=="ru" ? "ru-RU":"en-US"}
}

/// Long musical examples remain ordinary list buttons with stable hit targets.
/// A sheet also lets VoiceOver and larger type browse the complete commands.
private struct AssistantExamplesView:View {
    let language:String
    /// 60 · Opens "Whole song" with the example's words.
    var wholeSong:((String)->Void)? = nil
    let choose:(String,Bool)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {NavigationStack{List{
        if let wholeSong {
            let example=language.hasPrefix("ru") ? "Целая песня: грустный инди-поп про море":"A whole song: sad indie pop about the sea"
            Button{wholeSong(example)}label:{Label(WS.t("A whole song: sad indie pop about the sea"),systemImage:"sparkles")}.accessibilityIdentifier("assistant.example.whole-song")
        }
        ForEach(ArrangementExample.allCases) { example in
            Button(LocalizedStringKey(example.title)) { choose(example.prompt(language:language),false) }
                .accessibilityIdentifier("assistant.example."+example.rawValue)
        }
        Button("Create an editable groove"){choose(language.hasPrefix("ru") ? "Создай хаус грув; 8 тактов; Вариант 42":"Create a house groove; 8 bars; Seed 42",false)}.accessibilityIdentifier("assistant.example.sketch")
        Button("Tempo 110"){choose("Tempo 110",false)}
        Button("Key D minor"){choose("Key D minor",false)}
        // 84: one line in the examples' language, and the jazz command in it too (it put «Поджазуй» into an English field).
        if language.hasPrefix("ru"){Button("Припев 8 тактов: Am F C G по два такта"){choose("Припев 8 тактов: Am F C G по два такта",false)}}
        else{Button("Chorus 8 bars: Am F C G each 2 bars"){choose("Chorus 8 bars: Am F C G each 2 bars",false)}}
        Button("Jazz up this section"){choose(language.hasPrefix("ru") ? "Поджазуй":"Jazz it up",false)}.accessibilityIdentifier("assistant.example.jazzify")
        Button("Song: Intro 4 bars: Dm Gm A Dm; Chorus 8 bars: Dm Gm C F each 2 bars"){choose("Song: Intro 4 bars: Dm Gm A Dm; Chorus 8 bars: Dm Gm C F each 2 bars",false)}.accessibilityIdentifier("assistant.example.song-form")
        Button{choose(language.hasPrefix("ru") ? "Создай форму: интро 4 такта, куплет 8 тактов и припев 8 тактов. Тональность Ре минор, темп 108. Используй Dm7 Gm7 A7 Dm7.":"Create a song form: 4-bar intro, 8-bar verse and 8-bar chorus in D minor at 108 BPM, using Dm7 Gm7 A7 Dm7.",true)}label:{Label("Compose a whole song with Claude",systemImage:"sparkles")}.accessibilityIdentifier("assistant.example.ai-song")
    }.environment(\.defaultMinListRowHeight,52).navigationTitle("Examples").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}}
    .presentationDetents([.large]).tint(.mint)}
}

private struct SongFormTemplateMenu: View {
    let choose: (SongFormTemplate) -> Void
    var body: some View {
        Menu {
            ForEach(SongFormTemplate.allCases, id: \.self) { template in
                Button(LocalizedStringKey(template.title)) { choose(template) }
            }
        } label: {
            Label("Song form template", systemImage: "rectangle.split.3x1").frame(minHeight: 44)
        }.accessibilityIdentifier("assistant.form-template")
    }
}

/// U19 · "Why this" (reasons from the proposal's parameters), how bold another answer may be,
/// and "Another way" for requests with more than one good answer.
struct AssistantWhy: View {
    let rationale: AssistantRationale
    let canVary: Bool
    @Binding var boldness: Double
    let another: () -> Void
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(rationale.reasons.enumerated()), id: \.offset) { index, reason in
                        Label { Text(verbatim: reason).font(.subheadline).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "\(index + 1).circle") }
                            .accessibilityIdentifier("assistant.why.\(index)")
                    }
                }.padding(.top, 6)
            } label: {
                Text("Why this").font(.subheadline.weight(.semibold)).accessibilityIdentifier("assistant.why")
            }
            if canVary {
                HStack(spacing: 8) {
                    Text("Careful").font(.caption).foregroundStyle(Color.muted)
                    Slider(value: $boldness, in: 0...1).accessibilityLabel(Text("How boldly to change")).accessibilityIdentifier("assistant.boldness")
                    Text("Bold").font(.caption).foregroundStyle(Color.muted)
                }
                Button { another() } label: { Label("Another way", systemImage: "dice").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("assistant.another")
            } else {
                Text("This request has one exact answer.").font(.caption).foregroundStyle(Color.muted)
            }
        }
        .padding(12).modifier(StudioSurface())
    }
}
