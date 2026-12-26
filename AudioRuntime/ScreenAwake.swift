import UIKit

/// 84 · Keeps the screen on while somebody listens to a draft, records or waits for Claude, with the hands on an instrument
/// and not on the phone. A screen that locks by itself sends the app to the background, and that used to end «Listen» and
/// every recording. Each holder names its reason; the screen may sleep again when the last one lets go.
@MainActor enum ScreenAwake {
    enum Reason: Hashable { case preview, take, microphone, performance, claude, backingMode, tape, room }
    private static var reasons: Set<Reason> = []

    static func hold(_ reason: Reason, _ on: Bool) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        let awake = !reasons.isEmpty
        if UIApplication.shared.isIdleTimerDisabled != awake { UIApplication.shared.isIdleTimerDisabled = awake }
    }
}

/// 84 · Time to finish something after the app was left (iOS gives about half a minute).
@MainActor final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { self.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }

    /// How often the app was left (`Session.sceneChanged`): a request that failed can tell whether iOS cut its connection.
    static private(set) var leaves = 0
    static func appWasLeft() { leaves += 1 }

    /// Waits until the app is on screen again (at once when it is).
    static func untilBack() async throws {
        while UIApplication.shared.applicationState == .background { try await Task.sleep(for: .milliseconds(300)) }
    }
}
