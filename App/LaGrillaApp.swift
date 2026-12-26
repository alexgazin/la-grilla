import SwiftUI
import AVFoundation
import MusicDomain
@main struct LaGrillaApp: App {
    @State private var session = Session()
    @AppStorage("studio.appearance") private var appearance=0
    @Environment(\.scenePhase) private var phase
    init(){
        LaunchClock.mark();InterfacePreferences.prepareForTesting();StudioInstruments.register()
        // 66 · K: TipKit is configured once, and another app's music at launch is noted before the audio session is set.
        StudioOnboarding.prepare()
        // 59: UI tests that tried a tester link leave Claude as they found it: nothing stored, so the
        // route falls back to its default (the server only with `--builtin-claude`, else My Claude key).
        // Here, before the scene exists: XCTest opens a link by launching the app again with the same
        // arguments, and the link's code (onOpenURL) must outlive this reset. After bootstrap it came
        // too late and wiped the code the link had just saved.
        if ProcessInfo.processInfo.arguments.contains("--uitesting"),ProcessInfo.processInfo.arguments.contains("--reset-claude-access"){
            for key in [ClaudeSettings.routeKey,ClaudeSettings.codeKey,ClaudeSettings.serverKey]{UserDefaults.standard.removeObject(forKey:key)}
        }
        // 59: the pack install task, the launch's pack source for the library (`InstrumentLibrary.makePacks`)
        // and the launch check. BackgroundTasks needs it before launch ends; nothing under `--pack-source=none`.
        PackManager.registerBackgroundTasks()
    }
    var body: some Scene {
        // 66 · Every window's root is `TabletSceneRoot`: on iPhone (one window) it is the studio, as before; on iPad one
        // window at a time holds the studio and the others show their song (a window per song, `TabletWindows`).
        WindowGroup {TabletSceneRoot(session:session){studioWindow}}
        // 61 · I: the iPad menu bar and ⌘ overlay (design §4.7); empty until group I fills it.
        .commands{TabletCommands(session:session)}
        // 59: the pack downloads' background URLSession woke the app; return once it delivered its events.
        .backgroundTask(.urlSession(URLSessionPackSource.sessionIdentifier)){await PackManager.handleBackgroundURLSession()}
        // 66 · iPad: a song in a window of its own (File › Open in a new window, the sidebar's songs), restored with its
        // song. Links and files never open one: they go to the window with the studio.
        WindowGroup(id:TabletWindows.songWindow,for:UUID.self){song in TabletSceneRoot(session:session,song:song){studioWindow}}
        .handlesExternalEvents(matching:[])
    }
    /// The studio and the launch's work, in the window that holds the studio.
    private var studioWindow: some View {AppStartView(session:session).modifier(StudioDensityModifier()).modifier(StudioQATypeSize()).preferredColorScheme(appearance==1 ? .light:appearance==2 ? .dark:nil).tint(.mint).task {
        if ProcessInfo.processInfo.arguments.contains("--uitesting") && !ProcessInfo.processInfo.arguments.contains("--respect-appearance"){appearance=2}
        if let index=ProcessInfo.processInfo.arguments.firstIndex(of:"--appearance"),ProcessInfo.processInfo.arguments.count>index+1{appearance=ProcessInfo.processInfo.arguments[index+1]=="light" ? 1:2}
        await session.bootstrap()
        // 66: the one-time launch work runs once; a window that takes the studio later only picks up a waiting Siri or
        // Shortcuts request.
        guard TabletWindows.shared.launchOnce() else {if let request=LaunchRequest.take(){await session.handleLaunch(request)};return}
        // 59: sound packs, when this launch has a source (never under --pack-source=none).
        InstrumentLibrary.shared.attachLaunchPacks()
        if !ProcessInfo.processInfo.arguments.contains("--uitesting") { LocalDiagnostics.shared.start() }
        // UI fixture: behave as if Siri or Shortcuts had just run an intent.
        if ProcessInfo.processInfo.arguments.contains("--uitesting"), let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--launch-intent"),
           ProcessInfo.processInfo.arguments.count > index + 1, let kind = LaunchRequest.Kind(rawValue: ProcessInfo.processInfo.arguments[index + 1]) {
            LaunchRequest.post(LaunchRequest(kind: kind, bpm: kind == .newBeat ? 92 : nil))
        }
        if let request = LaunchRequest.take() { await session.handleLaunch(request) }
        Task { await ProjectSpotlight.refresh() }
        // I55: a connected game controller plays the pads.
        GamepadPads.shared.attach(session)
        // U70: once after an update, show what is new in this build.
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let lastShown = UserDefaults.standard.string(forKey: "whatsNew.lastBuild")
        if !ProcessInfo.processInfo.arguments.contains("--uitesting"), WhatsNew.shouldShow(lastShownBuild: lastShown, currentBuild: build), session.sheet == nil { session.sheet = .whatsNew }
        UserDefaults.standard.set(build, forKey: "whatsNew.lastBuild")
        // 58: UI tests open any sheet by name (`--sheet studioMix`) for the redesign screenshots.
        let launchArguments=ProcessInfo.processInfo.arguments
        if launchArguments.contains("--uitesting"),let index=launchArguments.firstIndex(of:"--sheet"),launchArguments.count>index+1,let sheet=Session.Sheet(rawValue:launchArguments[index+1]) {
            session.sheet = sheet
        }
        if let index=ProcessInfo.processInfo.arguments.firstIndex(of:"--screen"),ProcessInfo.processInfo.arguments.count>index+1 {
            let target=ProcessInfo.processInfo.arguments[index+1]
            if target=="midi" || target=="midi-mapped" {
                session.prepareMIDIFixture()
                session.sheet = .midiDevices;session.togglePlay()
                if target=="midi-mapped"{session.midi.learning = .filter;try? await Task.sleep(for:.milliseconds(500));session.midi.sendFixture()}
            }
            if target=="audio-tracks"{await session.installAudioFixture();session.sheet = .audioTracks}
            if target=="assistant-song-edit", let demo=try? SongEditDemo.project(name:NSLocalizedString("Two choruses",comment:"Song edit demo project")) {
                await session.open(demo)
            }
            // U12 fixtures: a blank song to check the empty-screen hints.
            if target=="empty-jam" || target=="empty-notes" {
                await session.open(Project(name:"Blank"))
                if target=="empty-jam"{session.tab=1}
                else{session.edit{try $0.addMelody()};session.sheet = .notes}
            }
            if target.hasPrefix("perform") {
                session.edit{p in try p.duplicateSection(p.sections[0].id,name:"Chorus")}
                session.sheet = .perform
                if target != "perform" {
                    session.startPerformance(record:true)
                    try? await Task.sleep(for:.milliseconds(900))
                    session.performance.queueSection(session.project.sections[1].id)
                    session.performance.setEffects(filter:-0.35,delay:0.2)
                    session.audio.pad(0)
                    try? await Task.sleep(for:.milliseconds(2500))
                    session.performance.stopRecording()
                    try? await Task.sleep(for:.milliseconds(200))
                    session.pollPerformance()
                    if target=="perform-export",let take=session.project.performanceTake{session.exportTake=take;session.exportPreset="wav";session.sheet = .export}
                }
            }
            if target=="notes" || target=="notes-mixer"{
                session.addMelody();if let id=session.noteTrackID,let t=session.project.tracks.first(where:{$0.id==id}),let pid=t.clips.first?.patternID{session.edit{p in if let i=p.patterns.firstIndex(where:{$0.id==pid}){p.patterns[i].notes=[NoteEvent(tick:0,duration:960,pitch:79),NoteEvent(tick:960,duration:480,pitch:76),NoteEvent(tick:1920,duration:1440,pitch:72),NoteEvent(tick:3840,duration:960,pitch:76),NoteEvent(tick:4800,duration:1920,pitch:79)]}}}
                if target=="notes"{session.sheet = .notes}else{for _ in 0..<4{session.addMelody()};session.tab=2}
            };if target.hasPrefix("voice"){session.sheet = .voice};if target.hasPrefix("assistant"){session.sheet = .assistant};if target.hasPrefix("harmony"){session.sheet = .harmony};if target=="settings"{session.sheet = .settings};if target=="jam"{session.tab=1};if target=="mixer"{session.tab=2};if target=="projects"{session.sheet = .projects};if target.hasPrefix("export"){session.exportPreset=target=="export-wav" ? "wav":target=="export-stems" ? "stems":"midi";session.sheet = .export}
        }
    }.onOpenURL{url in
        // 59: an access link turns Claude on through the La Grilla server. 66 · Guideline 2.2: neutral words.
        if ClaudeSettings.acceptAccessLink(url){session.showToast(AIStrings.t("Claude connected · access code"));return}
        // 61 · J: a room link (lagrilla://room#…, the host's QR code) joins that room; checked before the remix scheme.
        if RoomProtocol.isRoomLink(url){Task{await session.openRoomLink(url)};return}
        // 72: a tape preset link (lagrilla://tape?p=…) opens «Лента» with that preset.
        if session.openTapeLink(url){return}
        // 54: a remix link (lagrilla://remix#… or the remix page) opens as a new project with credit.
        if url.scheme?.lowercased()==RemixLink.scheme || RemixLink.payload(from:url) != nil{Task{await session.openRemix(url)}}
        // 61 · T: an audio or video file from Files, "Open in…" or Share goes to "Any song".
        else if SongImport.accepts(url){Task{await session.openSongFile(url)}}
        else{Task{await session.importProject(url)}}
    }
    .onReceive(NotificationCenter.default.publisher(for:.laGrillaLaunchRequest).receive(on:RunLoop.main)){_ in if let request=LaunchRequest.take(){Task{await session.handleLaunch(request)}}}
    .onChange(of:phase){_,value in session.sceneChanged(value)}
    .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:RunLoop.main)){n in
        let type=n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let options=n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
        session.runtimeTrace("notification.interruption type=\(type.map(String.init) ?? "none") options=\(options.map(String.init) ?? "none")")
        // 79 · The start of an interruption stops what runs; its end (with or without "should resume") only makes the engine ready again.
        if type == AVAudioSession.InterruptionType.ended.rawValue{session.interruptionEnded(shouldResume:AVAudioSession.InterruptionOptions(rawValue:options ?? 0).contains(.shouldResume))}
        else{session.interrupt(reason:"interruption type=\(type.map(String.init) ?? "none")")}
    }
    .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification).receive(on:RunLoop.main)){n in
        let raw=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        session.runtimeTrace("notification.route reason=\(raw.map(String.init) ?? "none")")
        if let raw, let reason=AVAudioSession.RouteChangeReason(rawValue:raw), reason == .oldDeviceUnavailable || reason == .newDeviceAvailable {session.routeChanged(oldDeviceLost:reason == .oldDeviceUnavailable,reason:raw)}
    }
    .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.mediaServicesWereResetNotification).receive(on:RunLoop.main)){_ in session.interrupt(reason:"media services reset")}
    }
}
