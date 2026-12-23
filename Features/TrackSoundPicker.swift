import AVFoundation
import SwiftUI
import MusicDomain

enum TrackSoundNames {
    static func current(_ track: Track) -> String {
        // 61: a plug-in names what plays; the built-in sound stays its stand-in (`builtIn`).
        if let plugin = track.instrumentPlugin { return plugin.name }
        return builtIn(track)
    }
    /// The track's own built-in sound (the stand-in of a plug-in track).
    static func builtIn(_ track: Track) -> String {
        // 58: a known studio sound names the track's sound; its v1 recording is only the fallback.
        // 59: so does every catalog instrument and recorded kit (generated names, RU and EN).
        if let name = InstrumentNames.title(track.studioSound) { return name }
        if let sound = track.instrumentSample { return sound.name }
        if track.role == .drums, let pads = track.padSamples, !pads.isEmpty {
            return NSLocalizedString("Custom kit", comment: "Drum kit with assigned samples")
        }
        return NSLocalizedString(title(track.presetVersion, role: track.role), comment: "Track sound")
    }
    static func title(_ version:Int,role:TrackRole)->String {
        guard let palette=SoundPalette(rawValue:version) else{return "Classic sound"}
        if palette == .legacy{return "Original sound"}
        switch (role,palette) {
        case (.harmony,.classic):return "Classic keys"
        case (.harmony,.warm):return "Warm keys"
        case (.harmony,.bright):return "Bright keys"
        case (.drums,.classic):return "Classic kit"
        case (.drums,.warm):return "Warm kit"
        case (.drums,.bright):return "Bright kit"
        case (.bass,.classic):return "Classic bass"
        case (.bass,.warm):return "Warm bass"
        case (.bass,.bright):return "Bright bass"
        case (.melody,.classic):return "Classic lead"
        case (.melody,.warm):return "Warm lead"
        case (.melody,.bright):return "Bright lead"
        default:return "Classic sound"
        }
    }
    static func detail(_ palette:SoundPalette)->String {
        switch palette {
        case .legacy:return "Preserves the sound of this older project."
        case .classic:return "The original built-in tone."
        case .warm:return "Rounder body and softer high frequencies."
        case .bright:return "More presence and upper harmonics."
        }
    }
}

/// A visible entry point that can be shared by Mixer, Jam and note editors.
struct TrackSoundButton:View {
    @Bindable var session:Session
    let trackID:UUID
    var compact=false
    @State private var presented=false
    private var track:Track?{session.displayProject.tracks.first{$0.id==trackID}}
    private var locked:Bool{session.performance.contextActive || session.recording || session.armed}
    var body:some View {
        if let track {
            Button{presented=true}label:{
                HStack(spacing:10){
                    if !compact {
                        Image(systemName:"waveform").font(.system(.body, weight: .medium))
                            .frame(width:32,height:32)
                            .background(Color.track(track).opacity(0.1),in:RoundedRectangle(cornerRadius:8,style:.continuous))
                    }
                    VStack(alignment:.leading,spacing:3){
                        Text(verbatim:pluginLine(track) ?? TrackVersionChip.line(track,session:session) ?? NSLocalizedString("Sound",comment:"Track sound"))
                            .font(compact ? .system(.caption2, weight: .medium):.caption).foregroundStyle(Color.muted)
                        Text(TrackSoundNames.current(track))
                            .font(compact ? .system(.caption2, weight: .semibold):.subheadline.weight(.semibold))
                            .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    }
                    if !compact{Spacer(minLength:0);Image(systemName:"chevron.right").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.muted)}
                }.frame(maxWidth:.infinity,minHeight:compact ? 44:48,alignment:.leading)
                    .padding(.horizontal,compact ? 7:12)
                    .padding(.vertical,compact ? 0:4)
                    .background(Color.panel,in:RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))
                    .overlay{RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous).stroke(Color.track(track).opacity(0.4),lineWidth:0.5)}
            }.buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.track(track))
                .disabled(locked)
                .accessibilityLabel(String(format:NSLocalizedString("Sound for %@",comment:"Track sound"),track.displayName))
                // 61: a plug-in track that plays its stand-in says so first ("Sound · stand-in · Model D").
                .accessibilityValue(pluginLine(track).map{line in line+" · "+TrackSoundNames.current(track)} ?? TrackSoundNames.current(track))
                // 59: the version is read as custom content; the value stays the name (58 tests compare it).
                .accessibilityCustomContent(Text("Version"),Text(verbatim:TrackVersionChip.spoken(track,session:session) ?? ""))
                .accessibilityIdentifier("sound.track.\(track.role.rawValue).\(trackID.uuidString)")
                .sheet(isPresented:$presented){TrackSoundPicker(session:session,trackID:trackID)}
        }
    }
    /// 61: a plug-in track whose plug-in is not playing here plays its stand-in (or its frozen sound).
    private func pluginLine(_ track:Track)->String?{
        guard track.instrumentPlugin != nil, PluginInstrumentHost.shared.phase(track.id)?.plays != true else{return nil}
        return PluginCopy.text("Sound · stand-in")
    }
}

struct TrackSoundPicker:View {
    @Bindable var session:Session
    let trackID:UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// After IPA 61: nil while an instrument plays the track (no palette is chosen until one is tapped).
    @State private var selectedVersion:Int?
    @State private var sourceID:UUID
    @State private var sourceRevision:Int
    @State private var previewing=false
    @State private var previewAlongsideTrack=false
    @State private var error:String?
    /// 59: the browser is pushed inside this navigation (no sheet on a sheet).
    @State private var path = NavigationPath()
    @State private var showSamples = false
    /// U29: a held row plays its sound; its release is not a tap.
    @State private var heldRow = false
    /// 58: the studio recording offer (Listen, hold for A/B, Update).
    @State private var audition = StudioAudition()
    @State private var heldListen = false
    @State private var upgrading = false
    /// 63: the instrument browser's choice and Apply live here, not on its page: an Apply outlives the
    /// page, the sheet stays while it runs, and an instrument chosen there but not applied is what the
    /// main button offers on the way back (never the old palette in its place).
    @State private var instrument = BrowserState()

    init(session:Session,trackID:UUID){
        self.session=session;self.trackID=trackID
        _selectedVersion=State(initialValue:session.project.tracks.first{$0.id==trackID}?.paletteSelection)
        _sourceID=State(initialValue:session.project.id)
        _sourceRevision=State(initialValue:session.project.revision)
    }
    private var track:Track?{session.project.tracks.first{$0.id==trackID}}
    private var locked:Bool{session.performance.contextActive || session.recording || session.armed}
    /// 84: while a plug-in plays the track the sheet holds no choice of its own that could be out of date: its controls act on the song
    /// as it is, and its own Remove, freeze and saved plug-in settings are edits too (they said "The project changed").
    private var contextMatches:Bool{session.project.id==sourceID && (session.project.revision==sourceRevision || track?.instrumentPlugin != nil) && track != nil}
    private var canChange:Bool{contextMatches && !locked && !instrument.applying}
    private var canApply: Bool { canChange && track?.appliesPalette(selectedVersion) == true }
    /// 63: an instrument plays the track and no palette is picked: the bar's action only closes the
    /// sheet, so nobody taps a palette just to confirm the instrument.
    private var instrumentPlays: Bool { track.map { $0.instrumentSample != nil || $0.studioSound != nil } ?? false }
    /// 63: the browser this sheet opens for the track (kits on the drum track).
    private var browserMode: InstrumentBrowserMode { track?.role == .drums ? .kits(trackID) : .assign(trackID) }
    /// 63: the instrument chosen (or heard with its button) in the browser that the track does not play yet.
    private var pendingInstrument: BrowserItem? {
        guard let item = instrument.selection, let track, !item.plays(on: track) else { return nil }
        return item
    }
    /// 63: what the main button does (`SoundSheetAction`): apply the browser's instrument, apply a
    /// palette, close, or wait while the instrument is put on the track.
    private var action: SoundSheetAction {
        guard let track else { return .unchanged }
        return SoundSheetAction.decide(track: track, palette: selectedVersion, pendingInstrument: pendingInstrument != nil, applying: instrument.applying)
    }
    private var actionEnabled: Bool {
        switch action {
        case .applyPalette: canApply
        case .applyInstrument: session.project.id == sourceID && track != nil && !locked
        case .done: true
        case .applying, .unchanged: false
        }
    }
    /// 63: an Apply of the browser's instrument that did not land, named on the sheet itself.
    private var instrumentError: String? {
        guard let failure = instrument.failure, failure.item == instrument.selection else { return nil }
        return PluginCopy.format("Couldn't apply “%@”. %@", failure.item.name, failure.message)
    }
    private var sounding:Bool{previewing && session.harmonyPreview && session.audio.playing}
    private var choices:[SoundPalette]{track?.presetVersion==1 ? [.legacy]+SoundPalette.selectable:SoundPalette.selectable}

    var body:some View {
        NavigationStack(path:$path) {
            ScrollView {VStack(alignment:.leading,spacing:18){
                if let track {
                    HStack(alignment:.center,spacing:14){
                        Image(systemName:track.role == .drums ? "square.grid.2x2.fill":"pianokeys")
                            .font(.system(size:23,weight:.medium)).foregroundStyle(Color.track(track))
                            .frame(width:52,height:52).background(Color.track(track).opacity(0.1),in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
                        VStack(alignment:.leading,spacing:6){
                            Text(track.displayName).font(.title2.weight(.semibold)).foregroundStyle(Color.studioText)
                            Text(TrackSoundNames.current(track))
                                .font(.caption).foregroundStyle(Color.muted)
                            TrackTierBadge(session: session, track: track).accessibilityIdentifier("sound.badge")
                        }
                        Spacer(minLength:0)
                    }.padding(.vertical,8)
                    if track.instrumentPlugin != nil {
                        // 61: a plug-in plays this track: its card, screen, Change, Remove and the frozen sound (design §3.2).
                        PluginSoundSection(session:session,trackID:trackID,enabled:canChange,change:{stopPreview();path.append(SoundRoute.plugins)})
                    } else { builtInSound(track) }
                }else{ContentUnavailableView("Track unavailable",systemImage:"waveform")}
                if !contextMatches{Text("The project changed. Close this picker and open it again.").font(.caption).foregroundStyle(Color.record)}
                if let track, track.instrumentPlugin == nil, track.role == .drums {
                    // 59: the kit card opens the kit browser; the pads stay under it.
                    RecordedKitCard(session: session, track: track, enabled: canChange) { stopPreview(); path.append(SoundRoute.kits) }
                    Button { stopPreview(); showSamples = true } label: { Label("Pad samples", systemImage: "waveform") }
                        .buttonStyle(StudioActionStyle(prominent: false)).disabled(!canChange)
                        .accessibilityIdentifier("sound.samples")
                } else if let track, track.instrumentPlugin == nil {
                    // 59: the card of the track's instrument opens the browser (id kept from 58).
                    instrumentCard(track)
                }
            }.padding(18)}.background(Color.ink)
                // 58: Apply floats on a bar without its own fill or seam; the scroll edge effect keeps it readable.
                .safeAreaBar(edge:.bottom){
                    VStack(alignment:.leading,spacing:8){
                        if let instrumentError {
                            // 63: an instrument Apply that did not land is said here too, never only on the browser page.
                            Label{Text(verbatim:instrumentError)}icon:{Image(systemName:"exclamationmark.circle")}
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.record)
                                .fixedSize(horizontal:false,vertical:true)
                                .accessibilityIdentifier("sound.instrument-error")
                        }
                        Button{mainAction()}label:{mainLabel.glassActionLabel(prominent:true)}
                            .luzFloatingAction(prominent:true)
                            .disabled(!actionEnabled)
                            .accessibilityIdentifier("sound.apply")
                    }
                    .padding(.horizontal,16).padding(.vertical,8)
                }
                .navigationTitle("Sound").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){stopPreview();dismiss()}.disabled(instrument.applying).accessibilityIdentifier("sound.cancel")}}
                .navigationDestination(for: SoundRoute.self) { route in
                    if route == .plugins {
                        PluginFamilyPage(session: session, trackID: trackID, onFinish: { path = NavigationPath(); refreshContext() })
                    } else {
                        // 63: the browser shares the sheet's state; an Apply that lands closes the whole sheet.
                        // Its sampler and plug-in pages still come back here (`onFinish`).
                        InstrumentBrowser(session: session, mode: route == .kits ? .kits(trackID) : .assign(trackID),
                                          onFinish: { path = NavigationPath(); instrument.selection = nil; refreshContext() },
                                          shared: instrument, onApplied: { item in applied(item) })
                    }
                }
        }.presentationDetents([.large]).presentationDragIndicator(.visible).tint(.mint)
            // 63: the sheet cannot be swiped away while the instrument is being put on the track.
            .interactiveDismissDisabled(instrument.applying)
            .onChange(of: path.count) { _, count in if count == 0 { refreshContext() } }
            // 84: the plug-in taken off here: the palettes and the instrument card come back alive.
            .onChange(of: track?.instrumentPlugin == nil) { _, _ in refreshContext() }
            .sheet(isPresented: $showSamples, onDismiss: refreshContext) {
                DrumSamplePicker(session: session, trackID: trackID, sourceID: sourceID)
            }
            .onAppear{instrument.watched=true}
            .onDisappear{stopPreview();audition.stop();instrument.watched=false}
            .onChange(of:session.project.id){_,_ in stopPreview()}
            .onChange(of:session.project.revision){_,_ in stopPreview()}
            .onChange(of:scenePhase){_,value in if value == .background{stopPreview()}}  // 84: not for Control Center
    }

    /// The built-in sound: the studio offers, the palettes and the preview (hidden while a plug-in plays the track).
    @ViewBuilder private func builtInSound(_ track: Track) -> some View {
                    if let offer = upgradeOffer(track) { upgradeNotice(offer) }
                    // 59: the light version plays and a full one exists: say what the full adds.
                    TrackFullOffer(session: session, track: track)
                    VStack(spacing:0){
                        ForEach(Array(choices.enumerated()),id:\.element.rawValue){index,palette in
                            paletteRow(palette,track:track)
                            if index<choices.count-1 {Rectangle().fill(Color.outline.opacity(0.6)).frame(height:0.5).padding(.leading,52)}
                        }
                    }.background(Color.panel,in:RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
                        .clipShape(RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous))
                        .overlay{RoundedRectangle(cornerRadius:Luz.Radius.card,style:.continuous).stroke(Color.outline.opacity(0.75),lineWidth:0.5)}
                    if instrumentPlays {
                        // 63: a palette is a different sound, not a way to confirm the instrument.
                        Text(verbatim:PluginCopy.format("Choosing a palette replaces “%@”.",TrackSoundNames.current(track)))
                            .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("sound.palette-replaces")
                    }
                    Text(LocalizedStringKey(previewAlongsideTrack || (!previewing && session.audio.playing) ? "Hear the sound with your track. Your notes stay unchanged.":"Preview plays a short example. Your notes stay unchanged."))
                        .font(.caption).foregroundStyle(Color.muted)
                    if previewAlongsideTrack || (!previewing && session.audio.playing){
                        Text("While playing, sound changes on the next bar.").font(.caption2).foregroundStyle(Color.muted)
                    }
                    VStack(alignment:.leading,spacing:10){
                        HStack(spacing:8){
                            Image(systemName:error != nil ? "exclamationmark.circle":sounding ? "speaker.wave.2.fill":"speaker")
                                .font(.system(.footnote, weight: .medium)).foregroundStyle(error != nil ? Color.record:Color.track(track)).frame(width:18)
                            Text(LocalizedStringKey(error != nil ? "Preview":sounding ? "PLAYING":"Ready"))
                                .font(.system(.caption,design:.monospaced,weight:.medium)).foregroundStyle(Color.muted)
                            Spacer(minLength:0)
                            Text(verbatim:selectedVersion.map{NSLocalizedString(TrackSoundNames.title($0,role:track.role),comment:"Track sound")} ?? TrackSoundNames.current(track))
                                .font(.caption.weight(.semibold)).foregroundStyle(Color.track(track)).multilineTextAlignment(.trailing)
                        }.frame(minHeight:24).accessibilityIdentifier("sound.preview.status")
                        Button{if sounding{stopPreview()}else{startPreview()}}label:{
                            Label(LocalizedStringKey(sounding ? "Stop preview":"Hear sound"),systemImage:sounding ? "stop.fill":"speaker.wave.2.fill")
                        }.buttonStyle(StudioActionStyle(color:Color.track(track),prominent:false))
                            .disabled(!canChange || selectedVersion == nil).accessibilityIdentifier("sound.preview")
                            .runtimeTraceValue(session)
                        Text("Preview follows your track and master levels.")
                            .font(.caption2).foregroundStyle(Color.muted)
                        Group {
                            if let error{Label{Text(LocalizedStringKey(error))}icon:{Image(systemName:"exclamationmark.circle")}.foregroundStyle(Color.record).accessibilityIdentifier("sound.error")}
                            else{Text(" ").accessibilityHidden(true)}
                        }.font(.caption).frame(maxWidth:.infinity,minHeight:36,alignment:.topLeading)
                    }.padding(.top,2)
    }

    /// 59 · "Instrument": the cover, the name and the tier badge of what the track plays (§1.1).
    private func instrumentCard(_ track: Track) -> some View {
        let entry = InstrumentCatalog.entry(track.studioSound)
        let cover = entry.map { BrowserItem.catalog($0.id).artwork } ?? FactoryInstrument.current(on: track).map { BrowserItem.factory($0).artwork } ?? InstrumentFamily.keys.artwork
        return Button { stopPreview(); path.append(SoundRoute.browser) } label: {
            HStack(spacing: 12) {
                InstrumentThumbnail(asset: cover, symbol: "pianokeys")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Instrument").font(.caption).foregroundStyle(Color.muted)
                    Text(verbatim: TrackSoundNames.current(track)).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                    TrackTierBadge(session: session, track: track)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
            }
            .padding(12).frame(minHeight: 76)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.75), lineWidth: 0.5) }
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card)).disabled(!canChange)
        .accessibilityIdentifier("sound.banks")
    }

    private func refreshContext() {
        guard sourceID == session.project.id, let track else { return }
        sourceRevision = session.project.revision
        selectedVersion = track.paletteSelection
    }

    // MARK: 63 · The main button

    @ViewBuilder private var mainLabel: some View {
        switch action {
        case .applying:
            HStack(spacing:8){ProgressView().tint(Color.ink);Text("Getting the instrument ready…").lineLimit(1)}
        case .applyInstrument:
            Text(verbatim:pendingInstrument?.applyTitle ?? "").lineLimit(1)
        case .done:
            Text("Done")
        case .applyPalette, .unchanged:
            Text("Apply sound")
        }
    }

    private func mainAction() {
        switch action {
        case .applyInstrument: applyInstrument()
        case .applyPalette: apply()
        case .done: stopPreview(); dismiss()
        case .applying, .unchanged: break
        }
    }

    /// The instrument chosen in the browser, applied from the sheet (the browser came back without it).
    private func applyInstrument() {
        guard actionEnabled, pendingInstrument != nil else { return }
        stopPreview(); audition.stop()
        instrument.apply(mode: browserMode, session: session, pick: nil) { item in applied(item) }
    }

    /// An instrument Apply landed: the whole sheet closes and a toast names the track and what it plays
    /// now (the mixer's label, `TrackSoundNames.current`).
    private func applied(_ item: BrowserItem) {
        stopPreview()
        let now = session.project.tracks.first { $0.id == trackID }
        dismiss()
        if let now {
            session.showToast(PluginCopy.format("The %@ track now sounds like “%@”", now.displayName, TrackSoundNames.current(now)))
        }
    }

    private func paletteRow(_ palette:SoundPalette,track:Track)->some View {
        let selected=selectedVersion==palette.rawValue
        return Button{
            if heldRow{heldRow=false;return}
            // 63: a palette picked after the browser is the newer choice; the instrument is no longer offered.
            selectedVersion=palette.rawValue;error=nil;instrument.selection=nil
            if sounding{startPreview()}
        }label:{
            HStack(spacing:12){
                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                    .font(.title3).foregroundStyle(selected ? Color.track(track):Color.muted)
                VStack(alignment:.leading,spacing:5){
                    Text(LocalizedStringKey(TrackSoundNames.title(palette.rawValue,role:track.role)))
                        .font(.headline).foregroundStyle(Color.studioText)
                    Text(LocalizedStringKey(TrackSoundNames.detail(palette)))
                        .font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength:0)
            }.frame(maxWidth:.infinity,minHeight:72,alignment:.leading).padding(.horizontal,14).padding(.vertical,10)
                .background(selected ? Color.track(track).opacity(0.1):Color.clear)
                .overlay(alignment:.leading){Rectangle().fill(selected ? Color.track(track):Color.clear).frame(width:3)}
        }.buttonStyle(StudioQuietButtonStyle()).disabled(!canChange)
            .accessibilityAddTraits(selected ? [.isSelected]:[])
            .accessibilityIdentifier("sound.palette.\(palette.rawValue)")
            .holdToPreview(suppressTap:$heldRow,start:{startPreview(palette);return previewing},stop:{stopPreview()})
    }

    private func startPreview(_ held:SoundPalette?=nil){
        if !session.harmonyPreview{previewing=false}   // 84: it ended by itself, with the song
        guard canChange,let palette=held ?? selectedVersion.flatMap(SoundPalette.init(rawValue:)) else{return}
        do{
            if !previewing{previewAlongsideTrack=session.audio.playing}
            if previewAlongsideTrack {
                var candidate=session.project
                guard let index=candidate.tracks.firstIndex(where:{$0.id==trackID})else{return}
                candidate.tracks[index].presetVersion=palette.rawValue
                candidate.tracks[index].instrumentSample = nil
                candidate.tracks[index].studioSound = nil
                session.previewAssistant(candidate,wholeSong:false,sectionID:session.section.id,rangeOverride:session.loopRange,loopOverride:session.loop)
            }else{
                let candidate=try TrackSoundPreview.project(from:session.project,trackID:trackID,palette:palette)
                session.previewHarmony(candidate,section:candidate.sections[0])
            }
            previewing=session.harmonyPreview
            error=session.audio.error
        }catch{self.error=error.localizedDescription}
    }
    private func stopPreview(){
        guard previewing else{return}
        previewing=false;previewAlongsideTrack=false;session.endHarmonyPreview()
    }
    private func apply(){
        guard canApply, let selectedVersion, SoundPalette(rawValue:selectedVersion) != nil else{return}
        stopPreview()
        let previous=session.project.revision
        session.edit{project in
            guard let index=project.tracks.firstIndex(where:{$0.id==trackID})else{throw MusicError.invalidProject}
            project.tracks[index].presetVersion=selectedVersion
            project.tracks[index].instrumentSample = nil
            project.tracks[index].studioSound = nil
        }
        if session.project.revision != previous{dismiss()}else{error=session.message}
    }

    // MARK: 58 · A studio recording is available

    /// The studio sound offered for this track: the studio piano while it plays the v1 piano.
    private func upgradeOffer(_ track: Track) -> StudioSound? {
        guard track.studioSound == nil, FactoryInstrument.piano.matches(name: track.instrumentSample?.name),
              StudioInstruments.isAvailable(.pianoV2) else { return nil }
        return .pianoV2
    }

    private func upgradeNotice(_ sound: StudioSound) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LuzNotice(kind: .info, symbol: "pianokeys", text: "A studio recording is available: 3 velocity layers, a long tail.")
            HStack(spacing: 8) {
                Button { if heldListen { heldListen = false } else { listen(sound, compare: false) } } label: {
                    Label(LocalizedStringKey(audition.playing ? "Stop preview" : "Listen"), systemImage: audition.playing ? "stop.fill" : "speaker.wave.2")
                }
                .buttonStyle(StudioActionStyle(prominent: false)).disabled(!canChange || upgrading)
                .holdToPreview(suppressTap: $heldListen, start: { listen(sound, compare: true); return true }, stop: { audition.stop() })
                .accessibilityIdentifier("sound.upgrade.listen")
                // 58: Apply sound on the bar is the screen's one lime action; Update sits in the content.
                Button { upgrade(sound) } label: {
                    if upgrading { ProgressView("Preparing instrument…") } else { Text("Update") }
                }
                .buttonStyle(StudioActionStyle(prominent: false)).disabled(!canChange || upgrading)
                .accessibilityIdentifier("sound.upgrade")
            }
        }
    }

    /// Tap: the studio recording. Hold: A (the current recording) then B (the studio one).
    private func listen(_ sound: StudioSound, compare: Bool) {
        if audition.playing && !compare { audition.stop(); return }
        stopPreview()
        error = nil
        audition.play(sound, compare: compare, session: session) { message in error = message }
    }

    /// One edit, one Undo: the track names the studio sound and keeps its v1 recording.
    private func upgrade(_ sound: StudioSound) {
        guard canChange else { return }
        audition.stop(); stopPreview()
        error = nil
        upgrading = true
        Task {
            defer { upgrading = false }
            do {
                let bank = try await SoundBankLibrary.shared.prepareStudioSound(sound.rawValue)
                guard contextMatches else { throw SampleError.stale }
                session.audio.samples.insertStudio(bank)
                let previous = session.project.revision
                session.edit { project in
                    guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { throw MusicError.invalidProject }
                    project.tracks[index].studioSound = sound.rawValue
                }
                if session.project.revision != previous { refreshContext() } else { error = session.message }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// 58 · Plays a studio sound's example (or A then B) once; stopping cancels and cleans up.
@MainActor @Observable final class StudioAudition {
    private(set) var playing = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var files: [URL] = []

    func play(_ sound: StudioSound, compare: Bool, session: Session, failed: @escaping @MainActor (String) -> Void) {
        stop()
        playing = true
        task = Task {
            do {
                let rendered = try await SoundBankLibrary.shared.auditionStudioSound(sound, compare: compare)
                guard !Task.isCancelled else {
                    for file in rendered { try? FileManager.default.removeItem(at: file) }
                    return
                }
                files = rendered
                guard session.ensureAudio() else { throw SoundBankError.cannotRender }
                for url in rendered {
                    try Task.checkCancellation()
                    let next = try AVAudioPlayer(contentsOf: url)
                    next.volume = 0.65
                    guard next.play() else { throw SoundBankError.cannotRender }
                    player = next
                    try await Task.sleep(for: .seconds(next.duration))
                }
                stop()
            } catch {
                // A newer example or a stop cancelled this one: leave the newer one alone.
                guard !(error is CancellationError), !Task.isCancelled else { return }
                failed(error.localizedDescription)
                stop()
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        player?.stop(); player = nil
        for file in files { try? FileManager.default.removeItem(at: file) }
        files = []
        playing = false
    }
}

// MARK: - 59 · Versions on the track

/// Pushes inside the Sound sheet: the instrument browser, or its kits mode for the drum track.
enum SoundRoute: Hashable { case browser, kits, plugins }

/// The mixer's version chip (BUILD59_DESIGN §4.2): "Sound · light", "Sound · full", "Sound · 42%"
/// or "Sound · stand-in" in the compact button's top line. Nil keeps "Sound": classic sounds, and
/// every light version while there is no pack source (UI tests see nothing new).
enum TrackVersionChip {
    @MainActor static func line(_ track: Track, session: Session) -> String? {
        guard let state = state(track, session: session) else { return nil }
        switch state {
        case .standIn: return NSLocalizedString("Sound · stand-in", comment: "Mixer version chip")
        case .light: return NSLocalizedString("Sound · light", comment: "Mixer version chip")
        case .full: return NSLocalizedString("Sound · full", comment: "Mixer version chip")
        case .downloading(let fraction): return String(format: NSLocalizedString("Sound · %lld%%", comment: "Mixer version chip"), Int64((fraction * 100).rounded()))
        }
    }

    /// VoiceOver's "Version": "light, full: 240 MB" (custom content, so the value stays the name).
    @MainActor static func spoken(_ track: Track, session: Session) -> String? {
        guard let state = state(track, session: session), let entry = InstrumentCatalog.entry(track.studioSound) else { return nil }
        switch state {
        case .light:
            let bytes = entry.full.flatMap { full in InstrumentLibrary.shared.downloadBytes(full.packID) } ?? 0
            return bytes > 0 ? String(format: NSLocalizedString("light, full: %@", comment: "Version"), InstrumentNames.bytes(bytes))
                : NSLocalizedString("tier.core", comment: "Version")
        case .full: return NSLocalizedString("tier.full", comment: "Version")
        case .standIn: return NSLocalizedString("tier.fallback", comment: "Version")
        case .downloading: return line(track, session: session)
        }
    }

    enum State: Equatable { case standIn, light, full, downloading(Double) }

    @MainActor static func state(_ track: Track, session: Session) -> State? {
        guard let entry = InstrumentCatalog.entry(track.studioSound) else { return nil }
        let library = InstrumentLibrary.shared
        let loaded = session.audio.samples.studioSounds.contains(entry.id)
        if !loaded {
            // Still decoding is not a stand-in yet; a pack-only instrument or a failed bank is.
            return library.songLoading.contains(entry.id) ? nil : .standIn
        }
        guard library.hasPackSource, let full = entry.full else { return nil }
        if case .downloading(let fraction)? = library.state(full.packID) { return .downloading(fraction) }
        return InstrumentBankCache.shared.tier(of: entry.id) == .full ? .full : .light
    }
}

/// "The light version plays… Full: every note, 5 layers, release and the room, 240 MB." with
/// Download in the track's Sound sheet (§4.2), or the download's progress.
struct TrackFullOffer: View {
    let session: Session
    let track: Track

    var body: some View {
        let library = InstrumentLibrary.shared
        if library.hasPackSource, let entry = InstrumentCatalog.entry(track.studioSound), let core = entry.core, let full = entry.full,
           let bytes = library.downloadBytes(full.packID) {
            let state = library.state(full.packID) ?? .available
            if case .downloading(let fraction) = state {
                LuzNotice(kind: .info, symbol: "arrow.down.circle", text: LocalizedStringKey(Self.downloading(fraction)))
                    .accessibilityIdentifier("sound.full-offer")
            } else if !state.isPlayable, !state.isActive {
                LibraryNoticeCard(kind: .info, symbol: "circle.lefthalf.filled", text: offer(entry, core: core, full: full, bytes: bytes),
                                  identifier: "sound.full-offer",
                                  actions: [(NSLocalizedString("Download", comment: "Sound sheet"), "sound.full-offer.download", { library.download([full.packID]) })])
            }
        }
    }

    static func downloading(_ fraction: Double) -> String {
        String(format: NSLocalizedString("Full version downloading · %lld%%. It switches in from the next bar.", comment: "Sound sheet"), Int64((fraction * 100).rounded()))
    }

    private func offer(_ entry: InstrumentEntry, core: CoreAsset, full: PackRef, bytes: Int64) -> String {
        let light = String.localizedStringWithFormat(NSLocalizedString("The light version plays: %lld velocity layers, a note every %@ semitones.", comment: "Sound sheet"),
                                                     Int64(core.layers), entry.tier == .hero ? "2" : "2–3")
        let rich = String.localizedStringWithFormat(NSLocalizedString("Full: every note, %lld layers, release and the room, %@.", comment: "Sound sheet"),
                                                    Int64(full.layers), InstrumentNames.bytes(bytes))
        return light + " " + rich
    }
}
