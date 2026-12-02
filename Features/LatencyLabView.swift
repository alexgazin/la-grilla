import SwiftUI
import UIKit
import MusicDomain

/// 60 · The latency lab (design §4, architect A4; group L). Pushed inside Settings; the route alert's
/// "Check latency" and Jam's route badge open Settings on it (`LatencyLabRoute`). Opaque cards, no
/// glass and no blur: the pad and the ring are instruments. One lime action: Measure.
struct LatencyLabView: View {
    @Bindable var session: Session
    @State private var lab = LatencyLabController()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                LatencyRouteCard(lab: lab, session: session)
                LatencyRefusalNotice(lab: lab, session: session)
                if lab.saved(session) == nil, !isResult { ArtPlate(asset: "latency-lab", height: 120) }
                LatencyMeasureCard(lab: lab, session: session)
                LatencyTouchCard(lab: lab, session: session)
                LatencyLowModeCard()
                LatencySavedList(lab: lab, session: session)
                LatencyTapFallback(lab: lab, session: session)
                Text(LatencyCopy.text("Measured on the iPhone; no sound leaves it.")).font(.caption).foregroundStyle(Color.muted)
            }
            .padding(StudioMetrics.standard)
        }
        .accessibilityIdentifier("latency.lab")
        .navigationTitle(LatencyCopy.text("Latency"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { lab.leave() }
    }

    private var isResult: Bool { if case .result = lab.phase { true } else { false } }
}

/// A notice with the lab's own copy (already in the reader's language: `Latency.strings`).
@MainActor private func latencyNotice(_ kind: LuzNotice.Kind, symbol: String? = nil, _ text: String, action: (title: String, run: () -> Void)? = nil) -> LuzNotice {
    let actions: [(title: LocalizedStringKey, run: () -> Void)] = action.map { item in [(title: LocalizedStringKey(item.title), run: item.run)] } ?? []
    return LuzNotice(kind: kind, symbol: symbol, text: LocalizedStringKey(text), actions: actions)
}

/// An opaque card (design §4.2: matte cards, no glass).
private struct LatencyCard<Content: View>: View {
    let identifier: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) { content }
            .padding(StudioMetrics.standard)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: Route

private struct LatencyRouteCard: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        let kind = lab.routeKind(session)
        let value = LatencyCopy.routeValue(milliseconds: lab.saved(session), record: lab.record(session), typical: AudioRouteAdvice.typicalLatency(kind))
        HStack(spacing: StudioMetrics.compact) {
            Image(systemName: kind.symbol).font(.system(size: 32)).foregroundStyle(Color.mint).frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(LatencyCopy.routeNow(kind)).font(.headline)
                Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 72)
        .padding(.horizontal, StudioMetrics.standard)
        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("latency.route")
    }
}

/// Bluetooth and AirPlay: the measurement does not start, and the lab says why (manager decision).
private struct LatencyRefusalNotice: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        if case .refused(let failure, let typical) = lab.policy(session) {
            VStack(alignment: .leading, spacing: StudioMetrics.tight) {
                if failure == .bluetooth {
                    latencyNotice(.caution, symbol: "airpods", bluetoothText)
                    Text(LatencyCopy.format("Turn Bluetooth off to measure. Until then I use a typical %@.", LatencyCopy.milliseconds(Double(typical))))
                        .font(.footnote).foregroundStyle(Color.muted)
                } else {
                    latencyNotice(.caution, symbol: "airplayaudio", LatencyCopy.text("AirPlay delays sound by seconds, so it can't be measured here. Use the speaker or headphones to play and record."))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("latency.bluetooth")
        }
    }

    private var bluetoothText: String {
        let range = AudioRouteAdvice.bluetoothLagMilliseconds
        return LatencyCopy.format("Bluetooth headphones lag %@–%@: the sound comes after your touch. For recording and live playing use wired headphones or the speaker.",
                                  LatencyCopy.number(Double(range.lowerBound)), LatencyCopy.milliseconds(Double(range.upperBound)))
    }
}

// MARK: Recording delay

private struct LatencyMeasureCard: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        LatencyCard(identifier: "latency.measure") {
            SmallHeading(verbatim: LatencyCopy.text("Recording delay"))
            switch lab.phase {
            case .measuring(let done): LatencyProgress(lab: lab, done: done)
            case .analysing: LatencyProgress(lab: lab, done: LatencyLab.probes)
            case .result(let result): LatencyResultView(lab: lab, session: session, result: result)
            case .idle, .failed: LatencySteps(lab: lab, session: session)
            }
        }
    }
}

private struct LatencySteps: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        if case .failed(let failure) = lab.phase { LatencyFailureNotice(failure: failure) }
        if lab.busy(session) {
            latencyNotice(.info, LatencyCopy.text("Stop the song to measure.")).accessibilityIdentifier("latency.error.busy")
        }
        if let saved = lab.saved(session), lab.bufferChanged(session) {
            latencyNotice(.info, LatencyCopy.text("This value was measured with a different buffer. Measure again for exact takes."))
                .accessibilityValue(LatencyCopy.milliseconds(saved))
        }
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                Text(verbatim: "\(index + 1)").font(StudioTypography.index).foregroundStyle(Color.mint).frame(width: 18)
                Text(step).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        Button { lab.measure(session) } label: {
            Text(LatencyCopy.text("Measure")).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
        }
        .buttonStyle(StudioActionStyle(prominent: true))
        .disabled(refused || lab.busy(session) || lab.listening)
        .accessibilityIdentifier("latency.start")
    }

    private var refused: Bool { if case .refused = lab.policy(session) { true } else { false } }

    private var steps: [String] {
        let listen = LatencyCopy.count("Five seconds of quiet: the iPhone clicks %lld times and listens to itself.", Int64(LatencyLab.probes))
        switch LatencyLab.setup(for: lab.routeKind(session)) {
        case .table: return [LatencyCopy.text("Put the iPhone on a table, screen up."), LatencyCopy.text("Turn the volume above half."), listen]
        case .earbud: return [LatencyCopy.text("Rest one earbud on the mic at the bottom of the iPhone."), LatencyCopy.text("Turn the volume above half."), listen]
        case .interface: return [LatencyCopy.text("Plug the interface's output into its input, or hold its mic to the speaker."), LatencyCopy.text("Turn the volume above half."), listen]
        }
    }
}

private struct LatencyFailureNotice: View {
    let failure: LatencyLabFailure
    var body: some View {
        if failure == .microphoneDenied {
            latencyNotice(.caution, symbol: "mic.slash", message, action: (LatencyCopy.text("Open Settings"), { openSettings() }))
                .accessibilityIdentifier("latency.error.mic")
        } else if failure != .bluetooth, failure != .airPlay {
            latencyNotice(.caution, message).accessibilityIdentifier("latency.error." + failure.identifier)
        }
    }

    private var message: String {
        switch failure {
        case .microphoneDenied: LatencyCopy.text("The iPhone needs the microphone to hear its own clicks.")
        case .noisy: LatencyCopy.text("The clicks are lost in the noise. Find somewhere quieter and try again.")
        case .silent: LatencyCopy.text("I can't hear the clicks. Turn the volume up and uncover the mic.")
        case .spread(let milliseconds): LatencyCopy.format("The numbers jump (%@): the iPhone isn't flat or it's noisy. Try again.", "±" + LatencyCopy.milliseconds(milliseconds / 2))
        case .busy: LatencyCopy.text("Stop the song to measure.")
        case .interrupted: LatencyCopy.text("The check was interrupted. Start again?")
        case .bluetooth, .airPlay: ""
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// The ring fills one step per click (`.linear(0.2)`; at once with Reduce Motion).
private struct LatencyProgress: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lab: LatencyLabController
    let done: Int
    var body: some View {
        let total = LatencyLab.probes
        VStack(spacing: StudioMetrics.compact) {
            ZStack {
                Circle().stroke(Color.outline, lineWidth: 8)
                Circle().trim(from: 0, to: CGFloat(done) / CGFloat(total))
                    .stroke(Color.mint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.2), value: done)
                Text(LatencyCopy.format("%@ of %@", "\(done)", "\(total)")).font(StudioTypography.value)
            }
            .frame(width: 96, height: 96)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LatencyCopy.text("Recording delay"))
            .accessibilityValue(LatencyCopy.format("%@ of %@", "\(done)", "\(total)"))
            .accessibilityIdentifier("latency.progress")
            LatencyLevel(level: lab.level)
            if lab.loudRoom { Text(LatencyCopy.text("Quiet, please…")).font(.callout).foregroundStyle(Color.muted) }
            Button(LatencyCopy.text("Cancel")) { lab.cancel() }
                .buttonStyle(StudioQuietButtonStyle()).frame(minHeight: 44).accessibilityIdentifier("latency.cancel")
        }
        .frame(maxWidth: .infinity)
    }
}

/// A small level meter (functional drawing): twelve segments from −60 to 0 dBFS.
private struct LatencyLevel: View {
    let level: Double
    var body: some View {
        let lit = Int(((min(0, max(-60, level)) + 60) / 60 * 12).rounded())
        HStack(spacing: 3) {
            ForEach(0..<12, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(index < lit ? Color.mint : Color.outline.opacity(0.5)).frame(width: 10, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LatencyResultView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lab: LatencyLabController
    let session: Session
    let result: LoopbackResult
    var body: some View {
        Text(LatencyCopy.milliseconds(result.milliseconds))
            .font(.system(size: 48, weight: .medium, design: .monospaced))
            .contentTransition(reduceMotion ? .identity : .numericText())
            .accessibilityLabel(LatencyCopy.format("Latency %@, saved for %@", LatencyCopy.milliseconds(result.milliseconds), LatencyCopy.routeName(lab.routeKind(session))))
            .accessibilityIdentifier("latency.result")
        Text(LatencyCopy.count("Spread %@ over %lld clicks", "±" + LatencyCopy.milliseconds(result.spreadMilliseconds / 2), Int64(result.found)))
            .font(.callout).foregroundStyle(Color.muted).accessibilityIdentifier("latency.spread")
        if let system = result.systemMilliseconds, let difference = result.systemDifference {
            Text(LatencyCopy.format("iOS says %@: %@ apart", LatencyCopy.milliseconds(system), LatencyCopy.milliseconds(abs(difference))))
                .font(.callout).foregroundStyle(Color.muted).accessibilityIdentifier("latency.system")
        }
        Text(LatencyCopy.format("Saved for %@: takes now land on the grid.", LatencyCopy.routeName(lab.routeKind(session)))).font(.callout)
        LatencyVerifyRow(lab: lab, session: session)
        HStack(spacing: StudioMetrics.tight) {
            Button(LatencyCopy.text("Measure again")) { lab.measure(session) }
                .buttonStyle(StudioQuietButtonStyle()).frame(minHeight: 44).accessibilityIdentifier("latency.retry")
                .disabled(lab.busy(session) || lab.listening)
            Button(LatencyCopy.text("Reset")) { lab.reset(routeKey: lab.routeKey(session), session: session) }
                .buttonStyle(StudioQuietButtonStyle()).frame(minHeight: 44).accessibilityIdentifier("latency.reset")
        }
    }
}

/// Verify: three clicks through the take path land within ±5 ms of where the saved value puts them.
private struct LatencyVerifyRow: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Button { lab.verify(session) } label: {
                Label(LatencyCopy.text("Check with three clicks"), systemImage: "checkmark.seal").frame(minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle())
            .disabled(lab.listening || lab.busy(session) || lab.saved(session) == nil)
            .accessibilityIdentifier("latency.verify")
            if let line = verdict {
                Text(line).font(.callout).foregroundStyle(passed ? Color.mint : Color.studioText).accessibilityIdentifier("latency.verify.result")
            }
        }
    }

    private var passed: Bool { if case .result(let result) = lab.verifyPhase { result.passed } else { false } }

    private var verdict: String? {
        switch lab.verifyPhase {
        case .idle: nil
        case .running: LatencyCopy.text("Checking…")
        case .unheard: LatencyCopy.text("I couldn't hear the check clicks. Turn the volume up and try again.")
        case .result(let result):
            result.passed ? LatencyCopy.format("Takes land within %@ of the grid.", LatencyCopy.milliseconds(max(0.1, abs(result.residualMilliseconds))))
                : LatencyCopy.format("Takes land %@ off the grid: measure again.", LatencyCopy.milliseconds(abs(result.residualMilliseconds)))
        }
    }
}

// MARK: Touch → sound

private struct LatencyTouchCard: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        LatencyCard(identifier: "latency.touch") {
            SmallHeading(verbatim: LatencyCopy.text("Touch to sound"))
            Text(LatencyCopy.count("Tap the pad %lld times; I'll hear both your finger and the sound.", Int64(LatencyLab.touchTaps))).font(.callout)
            LatencyTouchPad(lab: lab, session: session)
            Text(counter).font(StudioTypography.value).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
            if case .result(let result) = lab.touchPhase { LatencyTouchResult(lab: lab, result: result) }
            if lab.touchPhase == .unheard {
                latencyNotice(.caution, LatencyCopy.text("I couldn't hear your taps. Tap firmly on the pad, close to the mic."))
            }
        }
    }

    private var counter: String {
        switch lab.touchPhase {
        case .listening(let taps): LatencyCopy.format("%@ of %@", "\(taps)", "\(LatencyLab.touchTaps)")
        case .starting: LatencyCopy.text("Listening…")
        case .analysing: LatencyCopy.format("%@ of %@", "\(LatencyLab.touchTaps)", "\(LatencyLab.touchTaps)")
        default: LatencyCopy.format("%@ of %@", "0", "\(LatencyLab.touchTaps)")
        }
    }
}

private struct LatencyTouchResult: View {
    let lab: LatencyLabController
    let result: TouchToSoundResult
    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text(lab.touchSentence(result)).font(.headline.monospacedDigit()).accessibilityIdentifier("latency.touch.result")
            if let engine = result.engineMilliseconds {
                Text(LatencyCopy.format("%@ of that is the sound engine.", LatencyCopy.milliseconds(engine))).font(.footnote).foregroundStyle(Color.muted)
            }
            Text(LatencyCopy.format("Under %@ feels like a real instrument. %@–%@ is noticeable in fast parts. Over %@: turn on low-latency mode or use wired headphones.",
                                    LatencyCopy.milliseconds(LatencyLab.instrumentMilliseconds), LatencyCopy.number(LatencyLab.instrumentMilliseconds),
                                    LatencyCopy.number(LatencyLab.noticeableMilliseconds), LatencyCopy.number(LatencyLab.noticeableMilliseconds)))
                .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The opaque test pad (drums colour, light and 0.22 s decay like Jam; fill only with Reduce Motion).
/// A UIKit touch layer reads each `UITouch` timestamp, which `lg_pad_at` stamps.
private struct LatencyTouchPad: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lab: LatencyLabController
    let session: Session
    @State private var lit = false
    var body: some View {
        RoundedRectangle(cornerRadius: Luz.Radius.pad, style: .continuous)
            .fill(lit ? Color.drums : Color.drums.opacity(0.35))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.pad, style: .continuous).strokeBorder(Color.drums, lineWidth: 1.5) }
            .overlay { Image(systemName: "hand.tap").font(.title2).foregroundStyle(Color.ink).accessibilityHidden(true) }
            .frame(maxWidth: .infinity).frame(height: 120)
            .overlay { LatencyTouchLayer { uptime in touched(uptime) } }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(LatencyCopy.text("Test pad"))
            .accessibilityAction { touched(ProcessInfo.processInfo.systemUptime) }
            .accessibilityIdentifier("latency.touch.pad")
            .disabled(lab.busy(session))
    }

    private func touched(_ uptime: TimeInterval) {
        lab.padTouched(session, uptime: uptime)
        lit = true
        let fade = !reduceMotion
        Task { @MainActor in
            // Light, then a 0.22 s decay as in Jam; Reduce Motion only switches the fill back.
            try? await Task.sleep(for: .milliseconds(fade ? 16 : 120))
            if fade { withAnimation(.easeOut(duration: 0.22)) { lit = false } } else { lit = false }
        }
    }
}

/// Reports each touch's `UITouch.timestamp` (system uptime) as soon as it lands.
private struct LatencyTouchLayer: UIViewRepresentable {
    let touched: (TimeInterval) -> Void
    func makeUIView(context: Context) -> TouchView {
        let view = TouchView(); view.isMultipleTouchEnabled = true; view.backgroundColor = .clear; view.touched = touched; return view
    }
    func updateUIView(_ view: TouchView, context: Context) { view.touched = touched }

    final class TouchView: UIView {
        var touched: ((TimeInterval) -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches { touched?(touch.timestamp) }
        }
    }
}

// MARK: Low-latency mode

private struct LatencyLowModeCard: View {
    @State private var controller = LowLatencyController.shared
    var body: some View {
        LatencyCard(identifier: "latency.low") {
            Toggle(isOn: Binding(get: { controller.enabled }, set: { on in controller.setEnabled(on) })) {
                Text(LatencyCopy.text("Low-latency mode")).font(.headline)
            }
            .tint(.mint)
            .frame(minHeight: 44)
            .accessibilityIdentifier("latency.low-mode")
            Text(LatencyCopy.text("Sound answers your touch faster in Jam, Perform and while recording. The iPhone works harder, the battery drains faster and the room gets lighter."))
                .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            if controller.enabled {
                Text(LatencyCopy.format("Buffer %@", LatencyCopy.milliseconds(bufferMilliseconds)))
                    .font(StudioTypography.value).accessibilityIdentifier("latency.buffer")
            }
            if controller.fellBack {
                latencyNotice(.info, LatencyCopy.text("The iPhone couldn't keep up, so I switched back to normal."))
                    .accessibilityIdentifier("latency.fallback")
            }
        }
    }
}

extension LatencyLowModeCard {
    /// What iOS gave once the mode is engaged; before that, what this iPhone will ask for.
    fileprivate var bufferMilliseconds: Double {
        let seconds: Double = controller.engaged ? (controller.actualBuffer ?? controller.targetBuffer) : controller.targetBuffer
        return seconds * 1000
    }
}

// MARK: Saved outputs

private struct LatencySavedList: View {
    let lab: LatencyLabController
    let session: Session
    var body: some View {
        let routes = lab.savedRoutes(session)
        if !routes.isEmpty {
            VStack(alignment: .leading, spacing: StudioMetrics.tight) {
                SmallHeading(verbatim: LatencyCopy.text("Saved"))
                ForEach(routes) { route in LatencySavedRow(lab: lab, session: session, route: route) }
            }
        }
    }
}

private struct LatencySavedRow: View {
    let lab: LatencyLabController
    let session: Session
    let route: LatencySavedRoute
    var body: some View {
        let name = LatencyCopy.routeName(route.kind)
        HStack(spacing: StudioMetrics.compact) {
            Image(systemName: route.kind.symbol).foregroundStyle(Color.muted).frame(width: 28).accessibilityHidden(true)
            Text(LatencyCopy.format("%@ · %@", name, LatencyCopy.milliseconds(route.milliseconds))).font(.body.monospacedDigit())
            Spacer(minLength: 4)
            Button(LatencyCopy.text("Reset")) { lab.reset(routeKey: route.routeKey, session: session) }
                .buttonStyle(StudioQuietButtonStyle()).frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(LatencyCopy.format("Reset %@", name))
                .accessibilityIdentifier(route.identifier + ".reset")
        }
        .padding(.horizontal, StudioMetrics.compact)
        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(route.identifier)
    }
}

// MARK: Tap it in by hand (the build-1 calibration, kept as the fallback)

private struct LatencyTapFallback: View {
    let lab: LatencyLabController
    let session: Session
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Button { withAnimation(Luz.uiTesting ? nil : Luz.Motion.morph) { open.toggle() } } label: {
                HStack {
                    Label(LatencyCopy.text("Tap it in by hand"), systemImage: "hand.tap")
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityValue(LocalizedStringKey(open ? "On" : "Off"))
            .accessibilityIdentifier("latency.tap")
            if open {
                LatencyCalibrationRow(session: session, onSave: { estimate in lab.savedTaps(estimate, session: session) },
                                      onReset: { lab.reset(routeKey: lab.routeKey(session), session: session) })
            }
        }
    }
}

// MARK: Settings entry points (design §10)

/// Settings › Timing › "Latency check", with this output's value ("Speaker · 23 ms" or "~12 ms").
struct LatencyLabSettingsRow: View {
    @Bindable var session: Session
    var body: some View {
        NavigationLink { LatencyLabView(session: session) } label: {
            LabeledContent(LatencyCopy.text("Latency check"), value: value)
        }
        .accessibilityIdentifier("settings.latency.lab")
    }

    private var value: String {
        let kind = session.routeKind
        guard let saved = session.routeLatency[session.currentRouteKey] else { return "~" + LatencyCopy.milliseconds(Double(AudioRouteAdvice.typicalLatency(kind))) }
        return LatencyCopy.format("%@ · %@", LatencyCopy.routeName(kind), LatencyCopy.milliseconds(saved))
    }
}

/// Settings › Audio › "Low-latency mode": the same switch as the lab's.
struct LowLatencySettingsToggle: View {
    @State private var controller = LowLatencyController.shared
    var body: some View {
        Toggle(LatencyCopy.text("Low-latency mode"), isOn: Binding(get: { controller.enabled }, set: { on in controller.setEnabled(on) }))
            .accessibilityIdentifier("settings.audio.low-latency")
    }
}

/// Pushes the lab when Settings was opened for it (`LatencyLabRoute`).
struct LatencyLabEntry: ViewModifier {
    let session: Session
    @Binding var open: Bool
    @State private var route = LatencyLabRoute.shared
    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $open) { LatencyLabView(session: session) }
            .onAppear { if route.consume() { open = true } }
            .onChange(of: route.requests) { _, _ in if route.consume() { open = true } }
    }
}
