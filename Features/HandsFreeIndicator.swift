import SwiftUI
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.2.2): the hands-free glyph next to "PLAYING" in the transport readout.
/// Not a button and not a new tap target (the readout's glass and Play stay as they are); its own VoiceOver
/// element. `ear` listening, `waveform` hearing speech, `mic.slash` paused without headphones; a 0.4 s lime flash
/// when a command is recognised (none with Reduce Motion).
struct HandsFreeIndicator: View {
    @Bindable var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if HandsFreeListener.enabled || Build60Launch.current.speechHandsFree, let listener = session.speech.handsFree, listener.status != .off {
            glyph(listener)
        }
    }

    private func glyph(_ listener: HandsFreeListener) -> some View {
        let symbol = switch listener.status {
        case .hearing: "waveform"
        case .pausedNoHeadphones, .pausedBluetooth: "mic.slash"
        default: "ear"
        }
        let value = switch listener.status {
        case .pausedNoHeadphones: "paused: no headphones"
        case .pausedBluetooth: "paused: Bluetooth"
        case .hearing: "hearing speech"
        default: "listening"
        }
        return Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            // 66: on the readout's glass the resting glyph is hierarchical, so it reads on Clear and Tinted.
            .foregroundStyle(listener.flash && !reduceMotion ? AnyShapeStyle(Color.mint) : AnyShapeStyle(.secondary))
            .frame(width: 16, height: 16)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Text("Hands-free", tableName: "Voice"))
            .accessibilityValue(Text(LocalizedStringKey(value), tableName: "Voice"))
            .accessibilityIdentifier("speech.hands-free.indicator")
    }
}

/// The hands-free notices (design §21.2.4): once a session, in the banner area.
struct HandsFreeNotices: View {
    @Bindable var session: Session
    var openCommands: () -> Void = {}

    var body: some View {
        if let listener = session.speech.handsFree {
            if listener.showBluetooth {
                // 60 integration: hands-free is wired-only (manager decision, BUILD60 §3); push-to-talk still works.
                LuzNotice(kind: .info, symbol: "headphones",
                          text: LocalizedStringKey(NSLocalizedString("Hands-free needs wired headphones: over Bluetooth the iPhone may switch them to call mode and the song sounds worse. For now, press and speak.", tableName: "Voice", comment: "")))
                    .accessibilityIdentifier("speech.hands-free.bluetooth")
                    .onTapGesture { listener.showBluetooth = false }
            } else if listener.showHeadphones {
                LuzNotice(kind: .info, symbol: "headphones",
                          text: LocalizedStringKey(NSLocalizedString("Hands-free listens only with headphones; otherwise the mic hears the song. For now, press and speak.", tableName: "Voice", comment: "")))
                    .accessibilityIdentifier("speech.hands-free.headphones")
                    .onTapGesture { listener.showHeadphones = false }
            } else if listener.showIntro {
                LuzNotice(kind: .info, symbol: "ear",
                          text: LocalizedStringKey(NSLocalizedString("Hands-free: “stop”, “again”, “record”, “tempo 90”, “louder drums”, “undo”. To turn it off, say “stop listening”.", tableName: "Voice", comment: "")),
                          actions: [(LocalizedStringKey(NSLocalizedString("All commands", tableName: "Voice", comment: "")), { listener.showIntro = false; openCommands() })])
                    .accessibilityIdentifier("speech.hands-free.intro")
                    .task { try? await Task.sleep(for: .seconds(8)); listener.showIntro = false }
            }
        }
    }
}
