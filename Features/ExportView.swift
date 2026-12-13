import LinkPresentation
import SwiftUI
import MusicDomain
import UIKit
struct ExportView:View {
    @Bindable var session:Session
    @State private var format:Session.ExportFormat = .midi
    /// U61: the export sheet opens on the format used last time.
    @AppStorage("export.lastFormat") private var lastFormat=Session.ExportFormat.midi.rawValue
    @State private var scope=0
    @State private var sampleRate=48000
    @State private var bits=24
    @State private var tail=2.0
    @State private var firstBar=1
    @State private var lastBar=4
    @State private var tracks:Set<UUID>=[]
    @State private var normalizeStems=false
    /// 54: a social clip of about 15, 30 or 60 seconds from the chorus, or the whole range.
    @State private var clip:ShareClip.Length = .whole
    @AppStorage("video.style") private var videoStyle=VideoStyle.map.rawValue
    @AppStorage("video.credit") private var videoCredit=true
    /// 59: "More about packs" opens the packs inside this navigation.
    @State private var showPacks=false
    private var take:PerformanceTake?{session.exportTake}
    private var project:Project{take?.source ?? session.project}
    private var formats:[Session.ExportFormat]{take==nil ? Session.ExportFormat.allCases:[.wav,.aac,.midi]}
    private var range:Range<Int>{
        if format == .video,clip != .whole,take==nil{return ShareClip.range(project,length:clip)}
        return scope==1 ? session.section.start..<session.section.start+session.section.length : scope==2 ? (firstBar-1)*barTicks..<lastBar*barTicks : 0..<session.project.length
    }
    var body:some View {
        NavigationStack {
            ScrollView {VStack(alignment:.leading,spacing:18){
                Text(LocalizedStringKey(take==nil ? "Take your idea further.":"Export your performance.")).font(StudioTypography.title.width(.expanded)).tracking(-0.6)
                // 70 · The studio version: the neural network plays the song again as a recording.
                if take==nil {Button{session.sheet = .studioTake}label:{HStack(spacing:12){Image(systemName:"sparkles").font(.title2).accessibilityHidden(true);VStack(alignment:.leading,spacing:3){Text(StudioCopy.text("Studio version")).font(StudioTypography.action);Text(StudioCopy.text("A neural network plays your song like a real band in a studio")).font(.caption).multilineTextAlignment(.leading)};Spacer(minLength:0);Image(systemName:"chevron.right").font(.caption.weight(.semibold))}.padding(14).frame(maxWidth:.infinity,minHeight:64,alignment:.leading).foregroundStyle(Color.ink).background(Color.mint,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))}.buttonStyle(StudioQuietButtonStyle(radius:Luz.Radius.card)).disabled(session.exportInProgress).accessibilityIdentifier("export.studioTake")}
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){ForEach(formats){option in
                    Button{if format != option{Luz.Haptics.selection()};withAnimation(Luz.Motion.snap){format=option}}label:{VStack(spacing:6){Image(systemName:symbol(option)).font(StudioTypography.icon).accessibilityHidden(true);Text(LocalizedStringKey(option.title)).font(StudioTypography.action).multilineTextAlignment(.center)}.frame(maxWidth:.infinity,minHeight:72).foregroundStyle(format==option ? Color.ink:Color.studioText).background(format==option ? Color.mint:Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))}.buttonStyle(StudioQuietButtonStyle(radius:Luz.Radius.card)).accessibilityIdentifier("format."+option.rawValue)
                }}.disabled(session.exportInProgress)
                if format == .video && take==nil {videoSettings}
                if format != .project && take==nil && !(format == .video && clip != .whole) {
                    StudioSegments(title:"Range",selection:$scope,options:[(0,"Entire song"),(1,"Selected section"),(2,"Bars")]).disabled(session.exportInProgress)
                    if scope==2 {VStack{Stepper("From bar \(firstBar)",value:$firstBar,in:1...lastBar);Stepper("Through bar \(lastBar)",value:$lastBar,in:firstBar...max(1,session.project.length/barTicks))}.font(.system(.subheadline)).disabled(session.exportInProgress)}
                }
                if format == .wav || format == .stems || format == .aac || format == .video || format == .dawproject {audioSettings}
                if format == .stems {VStack(alignment:.leading,spacing:10){SmallHeading(text:"TRACKS");ForEach(project.tracks){t in Toggle(t.displayName,isOn:Binding(get:{tracks.contains(t.id)},set:{on in if on{tracks.insert(t.id)}else{tracks.remove(t.id)}})).tint(.mint)}}.disabled(session.exportInProgress)}
                // 61 · T: the rights line for imported audio and the "Include stems" switch of a portable copy.
                if take==nil {StemExportSection(session:session,project:format == .project,audio:format != .midi && format != .musicxml)}
                if take==nil {Button{session.sheet = .publishText}label:{Label("Title, description and hashtags",systemImage:"text.quote").font(.system(.subheadline,weight:.semibold)).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}.buttonStyle(.plain).foregroundStyle(Color.mint).disabled(session.exportInProgress).accessibilityIdentifier("export.publish")}
                if take==nil {Button{session.sheet = .bandSheet}label:{Label("Band sheet: chords, lyrics and notes as PDF or MusicXML",systemImage:"doc.richtext").font(.system(.subheadline,weight:.semibold)).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}.buttonStyle(.plain).foregroundStyle(Color.mint).disabled(session.exportInProgress).accessibilityIdentifier("export.bandsheet")}
                // 61 · J: invite people nearby to edit this song together (design §2.1).
                if take==nil {Button{session.sheet = .room}label:{Label(RoomCopy.text("Invite to a room"),systemImage:"person.2.wave.2").font(.system(.subheadline,weight:.semibold)).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}.buttonStyle(.plain).foregroundStyle(Color.mint).disabled(session.exportInProgress).accessibilityIdentifier("export.room")}
                if let error=session.exportError {Text(LocalizedStringKey(error)).font(.system(.caption)).foregroundStyle(Color.record).accessibilityIdentifier("export.error")}
                if format == .stems && tracks.isEmpty {Text("Select at least one track.").font(.caption).foregroundStyle(Color.muted)}
                Text(description).font(.system(.caption)).foregroundStyle(Color.muted).lineSpacing(4)
                HStack{Text("\(project.tracks.count) tracks");Spacer();Text("\(Int(project.bpm)) BPM · 4/4")}.font(.system(.caption,design:.monospaced)).foregroundStyle(Color.muted)
                if session.exportInProgress {VStack(alignment:.leading,spacing:8){ProgressView(value:session.exportProgress).tint(.mint);Text("\(Int(session.exportProgress*100))%").luzNumeric(session.exportProgress).animation(.snappy,value:Int(session.exportProgress*100)).font(.system(.caption,design:.monospaced))}.accessibilityIdentifier("export.progress")}
                // 59: light versions are said before an audio export: download, wait, or export now (the default).
                if let summary=tierSummary{ExportTierNotice(session:session,summary:summary,start:startExport,showPacks:$showPacks)}
                // 61 · U: a track whose plug-in is not on this iPhone exports with its stand-in.
                if take==nil{PluginExportNotice(session:session,audio:format != .midi && format != .project && format != .musicxml)}
                // 61 · M: the master the file will carry; a tap opens Mastering (design §5.8).
                if take==nil && [.wav,.aac,.video,.ringtone].contains(format) {MasterExportLine(project:project){session.sheet = .master}}
                exportButton
                // 54: share the song as a link others open with "Make your version".
                if take==nil{RemixShareSection(session:session)}
            }.padding(18)}.background(Color.ink)
            .navigationTitle("Export").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented:$showPacks){SoundPacksView(session:session)}
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){session.cancelExport();session.sheet=nil}}}
        }.presentationDetents([.large])
        .onAppear{if take != nil{tail=0};if let preset=session.exportClip{clip=preset;session.exportClip=nil};if let preset=session.exportPreset,let selected=Session.ExportFormat(rawValue:preset){format=selected;session.exportPreset=nil}else if !Luz.uiTesting,take==nil,let last=Session.ExportFormat(rawValue:lastFormat){format=last};lastBar=session.project.length/barTicks;tracks=Set(project.tracks.map(\.id));if let bars=session.exportBarsPreset{scope=2;firstBar=bars.lowerBound+1;lastBar=min(session.project.length/barTicks,bars.upperBound+1);session.exportBarsPreset=nil}}
        .onDisappear{if session.exportInProgress{session.cancelExport()};session.waitingForPacks=[];session.pendingTierExport=nil}
    }
    /// 59: the audio formats render instruments; MIDI, MusicXML and the project carry none.
    private var tierSummary:TierNotice?{
        let library=InstrumentLibrary.shared
        _ = library.revision
        let notice=ExportTier.plan(project,availability:library.availability,memory:InstrumentBankCache.shared.memory,audio:format != .midi && format != .project && format != .musicxml)
        return notice.isNeeded ? notice:nil
    }
    private func startExport(){
        lastFormat=format.rawValue;session.videoStyle=VideoStyle(rawValue:videoStyle) ?? .map;session.videoCredit=videoCredit
        session.export(format:format,settings:WAVSettings(sampleRate:sampleRate,bitDepth:bits,tailSeconds:tail,normalizeStemsDBFS:format == .stems && normalizeStems ? -1:nil),range:range,tracks:tracks,performance:take)
    }
    /// The main lime action: "Export now" while light versions would play (`export.anyway`), else
    /// the export as before (`export.confirm`); waiting for packs, "Waiting for packs…".
    @ViewBuilder private var exportButton:some View{
        let notice=tierSummary != nil, waiting = !session.waitingForPacks.isEmpty
        let title:LocalizedStringKey=session.exportInProgress ? "Exporting…":waiting ? "Waiting for packs…":notice ? "Export now":format == .midi ? "Export MIDI":"Export"
        Button{startExport()}label:{HStack{if session.exportInProgress{ProgressView()};Text(title);Image(systemName:"arrow.up.right")}}
            .buttonStyle(StudioActionStyle()).accessibilityIdentifier(notice ? "export.anyway":"export.confirm")
            .disabled(session.exportInProgress || waiting || (format == .stems && tracks.isEmpty))
    }
    /// 54: how long the clip is, what it shows and whether it carries the credit.
    private var videoSettings:some View {
        VStack(alignment:.leading,spacing:12){
            StudioSegments(title:"Clip",selection:$clip,options:ShareClip.Length.allCases.map{($0,LocalizedStringKey($0.title))},identifier:"export.clip")
            if clip != .whole {
                Text(String(format:NSLocalizedString("From the chorus: %d bars, about %d s.",comment:"Video clip"),ShareClip.range(project,length:clip).count/barTicks,
                            Int(ShareClip.seconds(project,range:ShareClip.range(project,length:clip)).rounded())))
                    .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("export.clip-summary")
            }
            StudioSegments(title:"Picture",selection:Binding(get:{VideoStyle(rawValue:videoStyle) ?? .map},set:{videoStyle=$0.rawValue}),
                           options:VideoStyle.allCases.map{($0,LocalizedStringKey($0.title))},identifier:"export.video-style")
            Toggle("Show “Made with La Grilla”",isOn:$videoCredit).accessibilityIdentifier("export.credit")
        }.disabled(session.exportInProgress)
    }
    private func symbol(_ format:Session.ExportFormat)->String {
        switch format{case .midi:"pianokeys";case .wav:"waveform";case .stems:"square.stack.3d.up";case .project:"folder";case .aac:"music.note";case .video:"film";case .daw:"shippingbox";case .dawproject:"square.stack.3d.forward.dottedline";case .musicxml:"music.note.list";case .ringtone:"bell"}
    }
    private var audioSettings:some View {VStack(alignment:.leading,spacing:14){
        HStack{Text("Sample rate");Spacer();Picker("Sample rate",selection:$sampleRate){Text("44.1 kHz").tag(44100);Text("48 kHz").tag(48000)}.pickerStyle(.menu)}
        HStack{Text("Bit depth");Spacer();Picker("Bit depth",selection:$bits){Text("16 bit").tag(16);Text("24 bit").tag(24)}.pickerStyle(.menu)}
        HStack{Text("Tail");Spacer();Picker("Tail",selection:$tail){Text("0 s").tag(0.0);Text("1 s").tag(1.0);Text("2 s").tag(2.0);Text("5 s").tag(5.0);Text("10 s").tag(10.0)}.pickerStyle(.menu)}
        if format == .stems {Toggle("Normalize each stem to −1 dBFS",isOn:$normalizeStems).tint(.mint).accessibilityIdentifier("export.normalize-stems")}
    }.font(.system(.subheadline)).padding(14).modifier(StudioSurface()).disabled(session.exportInProgress)}
    private var description:LocalizedStringKey {
        if take != nil{return format == .midi ? "A finite MIDI sequence with section order, repeated notes, volume, pan and FX controllers. MIDI instruments and effects depend on your music software.":"The recorded section order and automation, rendered with the same instruments and effects as replay. A tail is optional."}
        if format == .project, project.arrangementRecipe != nil {
            return "This editable project includes the original description, arrangement plan, notes, instrument sounds and mix."
        }
        return switch format {
        case .midi:"For editing notes in your music software. Instrument sounds are not included in MIDI."
        case .wav:"A stereo audio file using the same instruments as playback. Your live transport keeps running during export."
        case .stems:"Aligned stereo WAV tracks include track gain, pan and EQ. Choose the stereo mix to include master effects and master gain."
        case .project:"A portable copy of the entire project, including notes, source recordings, sections and mixer settings. Import creates a separate project."
        case .aac:"A compact AAC file (.m4a, 256 kbps) of the same stereo mix as WAV, ready for messages and sharing."
        case .video:"A vertical 1080×1920 video (.mp4) of the same mix with a playhead moving over your song, ready for stories and reels."
        case .ringtone:"The first 30 seconds of the chosen bars as an iPhone ringtone (.m4r). In Files, share it to GarageBand or set it in Settings › Sounds."
        case .musicxml:"A lead sheet for notation apps (MuseScore, Sibelius, Dorico, Finale): the melody with chord symbols, lyrics and section marks."
        case .dawproject:"An open project for Cubase 14, Studio One, Bitwig, and Cubasis or n-Track on iPad: every part as notes and as aligned audio, with tempo, levels and section markers."
        case .daw:"One zip for Logic, GarageBand, Ableton, FL Studio or Reaper: every track as an aligned WAV from bar 1, song.mid with tempo, key and section markers, and a README with what to do."
        }
    }
}
struct ShareView:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController{
        // I45: a project file shows its song name and the app icon in the share sheet and AirDrop.
        let item:Any=url.pathExtension.lowercased()=="grillapack" ? ProjectShareItem(url:url):url
        return UIActivityViewController(activityItems:[item],applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}

/// The share sheet's preview card for a .grillapack: the song's name, "La Grilla project"
/// and the app icon.
final class ProjectShareItem:NSObject,UIActivityItemSource {
    let url:URL
    init(url:URL){self.url=url}
    func activityViewControllerPlaceholderItem(_ controller:UIActivityViewController)->Any{url}
    func activityViewController(_ controller:UIActivityViewController,itemForActivityType type:UIActivity.ActivityType?)->Any?{url}
    func activityViewControllerLinkMetadata(_ controller:UIActivityViewController)->LPLinkMetadata?{
        let metadata=LPLinkMetadata()
        metadata.originalURL=url
        metadata.url=url
        metadata.title=url.deletingPathExtension().lastPathComponent
        if let icon=Self.icon{metadata.iconProvider=NSItemProvider(object:icon);metadata.imageProvider=NSItemProvider(object:icon)}
        return metadata
    }
    private static var icon:UIImage?{
        guard let icons=Bundle.main.infoDictionary?["CFBundleIcons"] as? [String:Any],
              let primary=icons["CFBundlePrimaryIcon"] as? [String:Any],
              let files=primary["CFBundleIconFiles"] as? [String],let name=files.last else{return UIImage(named:"AppIcon")}
        return UIImage(named:name)
    }
}

/// 59 · The export's version notice (BUILD59_DESIGN §4.4): which instruments play light, "Download
/// full · 690 MB" right here, then "Export after download" while the packs come in, and the export
/// starts by itself once they are installed. "Export now" stays the main action.
struct ExportTierNotice:View {
    @Bindable var session:Session
    let summary:TierNotice
    let start:()->Void
    @Binding var showPacks:Bool

    private var names:[String]{summary.instruments.compactMap{id in InstrumentNames.title(id)}}
    /// The packs' way to playable together (group C: download 80 %, check and install 20 %).
    private var progress:Int64{
        let packs=session.waitingForPacks.isEmpty ? summary.packsInProgress:session.waitingForPacks
        return Int64((ExportTier.progress(packs,availability:InstrumentLibrary.shared.availability)*100).rounded())
    }
    private var choices:[ExportTier.Choice]{ExportTier.choices(summary)}

    /// "2 instruments will use their light versions: Piano, Strings."
    private var headline:String{
        String.localizedStringWithFormat(NSLocalizedString("%lld instruments will use their light versions: %@.",comment:"Export tier notice"),
                                         Int64(names.count),ListFormatter.localizedString(byJoining:names))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:8){
            LuzNotice(kind:.info,symbol:"circle.lefthalf.filled",text:LocalizedStringKey(headline))
            if !session.waitingForPacks.isEmpty {
                waitingRow
            } else if choices.contains(.downloadFull) && !choices.contains(.wait) {
                Button{InstrumentLibrary.shared.download(summary.packsToDownload)}label:{
                    Label(String(format:NSLocalizedString("Download full · %@",comment:"Export tier notice"),InstrumentNames.bytes(summary.downloadBytes)),systemImage:"arrow.down.circle")
                        .frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(StudioActionStyle(prominent:false)).accessibilityIdentifier("export.download-full")
            } else if choices.contains(.wait) {
                HStack(spacing:8){
                    Text(verbatim:String(format:NSLocalizedString("Downloading · %lld%%",comment:"Export tier notice"),progress)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    Spacer(minLength:8)
                    Button("Export after download"){wait()}.buttonStyle(StudioActionStyle(prominent:false)).accessibilityIdentifier("export.wait")
                }
            }
            Button("More about packs"){showPacks=true}.font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minHeight:44)
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("export.tier-notice")
    }

    private var waitingRow:some View {
        VStack(alignment:.leading,spacing:6){
            Text(verbatim:String(format:NSLocalizedString("Export starts on its own once the packs are installed · %lld%%. Keep the app open.",comment:"Export tier notice"),progress))
                .font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("export.waiting")
            Button("Don't wait"){session.waitingForPacks=[];session.pendingTierExport=nil}
                .buttonStyle(StudioActionStyle(prominent:false)).accessibilityIdentifier("export.waiting.cancel")
        }
    }

    /// The export starts by itself when every pack it waits for is installed (Session.refreshInstrumentTiers).
    private func wait(){
        session.waitingForPacks=summary.packsInProgress
        session.pendingTierExport={start()}
    }
}
