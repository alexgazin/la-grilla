import AVFoundation
import MusicDomain

/// 66 · Haptics stay out of a take on the built-in microphone (guidelines report, «Жесты и хаптика»): the Taptic
/// Engine is heard through it. Before, the microphone allowed haptics and system sounds during every recording.
/// Now they are allowed only while an external input records (a wired or Bluetooth headset, an interface), and
/// `Luz.Haptics` stays silent while the built-in microphone is open. The route is followed for the whole take.
@MainActor enum MicrophoneHaptics {
    /// The built-in microphone records now (a recording category with it as the input). The category is read again
    /// each time, so a take that ends without a route notification never leaves the haptics silent.
    static var builtInMicrophoneOpen: Bool { builtInInput && recording(AVAudioSession.sharedInstance().category) }
    private static var builtInInput = false
    private static var observer: NSObjectProtocol?

    private static func recording(_ category: AVAudioSession.Category) -> Bool { category == .playAndRecord || category == .record }

    /// Reads the session's category and input, sets whether haptics may play during the recording, and from the
    /// first call follows route and category changes (a headset plugged in mid-take, the take ending).
    static func refresh() {
        let session = AVAudioSession.sharedInstance()
        let isRecording = recording(session.category)
        let ports = isRecording ? session.currentRoute.inputs.map(\.portType.rawValue) : []
        let builtIn = AVAudioSession.Port.builtInMic.rawValue
        builtInInput = HapticsPolicy.builtInMicrophoneOpen(inputPorts: ports, builtIn: builtIn)
        if isRecording {
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(HapticsPolicy.allowsDuringRecording(inputPorts: ports, builtIn: builtIn))
        }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { refresh() }
        }
    }
}
