import MusicDomain
import SwiftUI
import UIKit

/// The project is not interactive until its stored document and audio graph
/// have finished bootstrapping. A launch surface never adds an artificial delay.
struct AppStartView: View {
    @Bindable var session: Session
    @AppStorage private var welcomeCompleted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showWelcome = false

    private var splashPreview: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--uitesting") && arguments.contains("--splash-preview")
    }

    private var previewReducesMotion: Bool {
        splashPreview && ProcessInfo.processInfo.arguments.contains("--splash-reduce-motion")
    }

    init(session: Session) {
        self.session = session
        let testing = ProcessInfo.processInfo.arguments.contains("--uitesting")
        _welcomeCompleted = AppStorage(wrappedValue: false, testing ? "studio.qa.welcomeCompleted" : "studio.welcomeCompleted")
    }

    var body: some View {
        Group {
            if session.ready && !splashPreview {
                StudioView(session: session)
                    .modifier(StudioMomentDonations(session: session))
                    .transition(.opacity)
            } else {
                LoadingSplashView(bootstrapReady: session.ready, qaPreview: splashPreview,
                                  qaReduceMotion: previewReducesMotion)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: session.ready)
        .onChange(of: session.ready, initial: true) { _, ready in
            guard ready, !splashPreview else { return }
            // Keep first-launch guidance from covering bootstrap errors and
            // recovery controls. The next successful launch can show it.
            guard session.message == nil, session.audio.error == nil else { return }
            let arguments = ProcessInfo.processInfo.arguments
            let testing = arguments.contains("--uitesting")
            let askedForWelcome = testing && arguments.contains("--show-welcome")
            if askedForWelcome || (testing && arguments.contains("--first-run")) { welcomeCompleted = false }
            // 66 · K: the first launch opens on a playing loop, not on the welcome form (FirstRunPolicy). UI tests
            // start as before unless they ask: `--show-welcome` for the sheet of 60, `--first-run` for the loop.
            let respectsWelcome = !testing || arguments.contains("--respect-welcome") || askedForWelcome || arguments.contains("--first-run")
            let fresh = session.entries.count == 0 || (session.entries.count == 1 && session.project.name == Project.demo().name)
            let context = FirstRunPolicy.Context(welcomeCompleted: welcomeCompleted, respectsWelcome: respectsWelcome,
                                                 showWelcome: askedForWelcome,
                                                 otherAudioPlaying: FirstRun.shared.otherAudioAtLaunch,
                                                 voiceOverRunning: UIAccessibility.isVoiceOverRunning,
                                                 freshLibrary: fresh)
            switch FirstRunPolicy.opening(context) {
            case .welcomeSheet:
                showWelcome = true
            case .playingLoop(let autoplay):
                welcomeCompleted = true
                Task { await session.beginFirstRun(autoplay: autoplay) }
            case .studio:
                // Songs of their own from before the welcome: they open on their work, and that is the first run done.
                if respectsWelcome && !welcomeCompleted { welcomeCompleted = true }
            }
        }
        .sheet(isPresented: $showWelcome, onDismiss: { welcomeCompleted = true }) {
            GettingStartedView(close: {
                welcomeCompleted = true
                showWelcome = false
            }, tour: {
                // U11: the demo song with the five-step tour.
                welcomeCompleted = true
                showWelcome = false
                Task { await session.startTour() }
            }, start: { path in
                // 60: Compose, Beat, Sing or Whole song, once the welcome sheet has gone.
                welcomeCompleted = true
                showWelcome = false
                session.startWelcomePath(path)
            })
            .presentationDragIndicator(.visible)
            .luzSheet(.content)
        }
    }
}

/// The same surface is used during real bootstrap and in an explicitly marked
/// QA visual preview. Neither path changes bootstrap work or invents progress.
private struct LoadingSplashView: View {
    let bootstrapReady: Bool
    let qaPreview: Bool
    let qaReduceMotion: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scanning = false

    private var reduceMotion: Bool { systemReduceMotion || (qaPreview && qaReduceMotion) }

    var body: some View {
        GeometryReader { geometry in
            let fullHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            let centerY = fullHeight / 2 - geometry.safeAreaInsets.top - 24
            let compact = geometry.size.height < 430
            ZStack {
                Color.ink.ignoresSafeArea()
                VStack(spacing: 22) {
                    // The BrandMark artwork, as in the launch storyboard; the name below says it.
                    Image("BrandMark").resizable().scaledToFit()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text(verbatim: "La Grilla")
                        .font(StudioTypography.display)
                        .foregroundStyle(Color.studioText)
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .frame(maxWidth: 280)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("splash.brand")
                }
                .frame(maxWidth: max(0, geometry.size.width - 48))
                .position(x: geometry.size.width / 2, y: centerY)
                VStack {
                    Spacer(minLength: 0)
                    VStack(spacing: 16) {
                        if !compact && !typeSize.isAccessibilitySize {
                            Text("Your idea. Your groove. Your track.")
                                .font(.subheadline).foregroundStyle(Color.muted)
                                .multilineTextAlignment(.center)
                        }
                        loadingActivity
                        Text("Opening your studio…")
                            .font(.footnote).foregroundStyle(Color.muted)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("splash.status")
                            .accessibilityValue(Text(verbatim: diagnostics))
                    }
                    .frame(maxWidth: 300)
                    .padding(.horizontal, 24)
                    .padding(.bottom, compact ? 16 : 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("studio.starting")
        }
        .onAppear { scanning = !reduceMotion }
        .onChange(of: reduceMotion) { _, value in scanning = !value }
        .onDisappear { scanning = false }
    }

    private var loadingActivity: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.outline.opacity(0.45))
            Capsule().fill(Color.mint).frame(width: 24)
                .offset(x: scanning && !reduceMotion ? 48 : 0)
        }
        .frame(width: 72, height: 3)
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.25).repeatForever(autoreverses: true), value: scanning)
        .accessibilityHidden(true)
    }

    private var diagnostics: String {
        guard qaPreview else { return "" }
        let state = SplashPreviewState(qaPreview: true, bootstrapReady: bootstrapReady,
                                       appearance: colorScheme == .dark ? "dark" : "light",
                                       reduceMotion: reduceMotion,
                                       systemReduceMotion: systemReduceMotion,
                                       qaReduceMotionOverride: qaPreview && qaReduceMotion,
                                       largeType: typeSize.isAccessibilitySize)
        guard let data = try? JSONEncoder().encode(state) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private struct SplashPreviewState: Encodable {
        let qaPreview: Bool
        let bootstrapReady: Bool
        let appearance: String
        let reduceMotion: Bool
        let systemReduceMotion: Bool
        let qaReduceMotionOverride: Bool
        let largeType: Bool
    }
}
