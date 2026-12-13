import AVFAudio
import SwiftUI
import UIKit

// MARK: - 66 · K: the microphone at the first recording, with one honest screen before the system alert
//
// HIG Privacy and App Review 5.1.1(iv) (the guidelines report, December 2026): permission is asked when a feature
// first needs it, never at launch; a screen before the system alert may explain why, with a single "Continue"
// button: no "Allow", no "Not now", no way past the system alert. Every recording entry point asks through
// `MicrophoneAccess.request()`. The primer shows only while the answer is still undetermined, and stays off under
// UI tests (they meet the system alert directly) unless a test passes `--mic-primer`.

@MainActor enum MicrophoneAccess {
    static var primerEnabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("--uitesting") || arguments.contains("--mic-primer")
    }

    /// The system's answer; the first time, after the primer.
    static func request() async -> Bool {
        if primerEnabled, AVAudioApplication.shared.recordPermission == .undetermined {
            await MicrophonePrimer.present()
        }
        return await AVAudioApplication.requestRecordPermission()
    }
}

/// The primer in its own window above the studio and any sheet. Concurrent requests wait for the same screen.
@MainActor enum MicrophonePrimer {
    private static var window: UIWindow?
    private static var pending: Task<Void, Never>?

    static func present() async {
        if let pending { await pending.value; return }
        let task = Task { @MainActor in await show() }
        pending = task
        await task.value
        pending = nil
    }

    private static func show() async {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let overlay = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: MicrophonePrimerView {
                window?.isHidden = true
                window = nil
                continuation.resume()
            })
            host.view.backgroundColor = .clear
            overlay.rootViewController = host
            overlay.windowLevel = .alert
            overlay.makeKeyAndVisible()
            window = overlay
        }
    }
}

private struct MicrophonePrimerView: View {
    let proceed: @MainActor () -> Void
    @State private var done = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "mic.fill").font(.title2).foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(verbatim: OnboardingCopy.text("La Grilla records your voice or instrument"))
                    .font(.title3.weight(.semibold)).foregroundStyle(Color.studioText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: OnboardingCopy.text("It turns them into chords, notes and audio tracks. Recordings stay on this iPhone unless you share them. iOS asks next, and you can change your answer in Settings at any time."))
                    .font(.callout).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    guard !done else { return }
                    done = true
                    proceed()
                } label: {
                    Text(verbatim: OnboardingCopy.text("Continue"))
                }
                .buttonStyle(StudioActionStyle())
                .accessibilityIdentifier("mic.primer.continue")
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: StudioMetrics.surfaceRadius, style: .continuous))
            .padding(24)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityIdentifier("mic.primer")
        }
        .tint(.mint)
    }
}
