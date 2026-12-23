import SwiftUI
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.1): "Speak" (`SpeechTalkButton`) in the Assistant, the action search and the
/// chord editor, with its status rows (`SpeechStatus`): listening, partial text, "On this iPhone / to Claude",
/// errors, the first download card and the privacy line. Our own recognizer on the iPhone; the audio never leaves
/// it. No glass of its own (§21.7), tap targets 44–48 pt, coral while listening.
private func voiceText(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Voice 2.0") }

struct SpeechTalkButton: View {
    @Bindable var session: Session
    let entry: VoiceEntry
    var size: CGFloat = 44
    /// Partial words as they come (the field shows them until the final text replaces them).
    var onPartial: ((String) -> Void)? = nil
    let onFinal: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressedAt: Date?
    @State private var beganHere = false

    private var engine: SpeechEngine { session.speech }
    private var listening: Bool { engine.listeningEntry == entry }
    private var working: Bool { engine.workingEntry == entry }

    var body: some View {
        glyph
            .frame(width: max(44, size), height: max(44, size))
            .background(listening ? Color.record.opacity(0.18) : Color.studioText.opacity(0.08), in: Circle())
            .overlay { if case .downloading(let fraction) = engine.store.state { progressRing(fraction) } }
            .contentShape(Circle())
            .gesture(press)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(listening ? "Stop" : "Speak", tableName: "Voice"))
            .accessibilityValue(Text(listening ? "listening" : "not listening", tableName: "Voice"))
            .accessibilityHint(Text("Hold and speak, or double-tap", tableName: "Voice"))
            .accessibilityAction { tap() }
            .accessibilityIdentifier(entry.identifier)
            .disabled(isDownloading)
    }

    private var isDownloading: Bool { if case .downloading = engine.store.state { return true }; return false }

    @ViewBuilder private var glyph: some View {
        if working {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size >= 48 ? 20 : 18, weight: .semibold))
                .foregroundStyle(listening ? Color.record : Color.mint)
                .symbolEffect(.pulse, isActive: listening && !reduceMotion)
                .overlay(alignment: .topTrailing) { badge }
        }
    }

    private var symbol: String {
        if listening { return "stop.fill" }
        if engine.failure == .microphone { return "mic.slash" }
        return "mic"
    }

    @ViewBuilder private var badge: some View {
        switch engine.store.state {
        case .missing: Image(systemName: "arrow.down.circle.fill").font(.system(size: 11)).foregroundStyle(Color.mint).offset(x: 6, y: -6)
        case .damaged, .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Color.studioText).offset(x: 6, y: -6)
        default: EmptyView()
        }
    }

    private func progressRing(_ fraction: Double) -> some View {
        Circle().trim(from: 0, to: max(0.02, fraction)).stroke(Color.mint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .rotationEffect(.degrees(-90)).padding(2)
    }

    /// Touch down starts listening (or ends it when already listening); a hold of more than half a second ends
    /// the phrase on release; a tap leaves it listening until the second tap or 1.5 s of quiet.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard pressedAt == nil else { return }
                pressedAt = Date()
                if listening { beganHere = false; engine.finish() } else { beganHere = true; begin() }
            }
            .onEnded { _ in
                if beganHere, let start = pressedAt, Date().timeIntervalSince(start) > 0.5, listening { engine.finish() }
                pressedAt = nil; beganHere = false
            }
    }

    private func tap() { if listening { engine.finish() } else { begin() } }

    private func begin() {
        Luz.Haptics.selection()
        engine.start(entry, onPartial: onPartial, onFinal: onFinal)
    }
}

/// The rows under (or above) a talk button: listening strip, understood row, errors, download card, privacy.
struct SpeechStatus: View {
    @Bindable var session: Session
    let entry: VoiceEntry
    /// The understood row ("On this iPhone: tempo 90" or "to Claude"); the caller decides.
    var understood: String? = nil
    var showsPrivacy = true
    /// 84: over content that scrolls (the chord editor's floating bar) the rows stand on a plate of their own. Without
    /// one the hint was drawn straight across the chord buttons under it, and neither could be read.
    var onPlate = false
    private var engine: SpeechEngine { session.speech }

    var body: some View {
        if onPlate {
            Group(subviews: rows) { shown in
                if !shown.isEmpty {
                    VStack(alignment: .leading, spacing: 8) { shown }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) { rows }
        }
    }

    @ViewBuilder private var rows: some View {
        if engine.offerEntry == entry { SpeechPackOffer(session: session) }
        if case .downloading(let fraction) = engine.store.state { downloading(fraction) }
        if engine.store.state == .damaged { repair }
        if engine.listeningEntry == entry { listeningStrip }
        if engine.workingEntry == entry {
            Label { Text("Working it out…", tableName: "Voice") } icon: { ProgressView().controlSize(.mini) }
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("speech.working")
        }
        if let failure = engine.failure, engine.listeningEntry == nil, engine.workingEntry == nil, engine.lastEntry == entry || failure == .microphone {
            failureRow(failure)
        }
        if let understood = understood ?? engine.understood[entry], engine.listeningEntry == nil, engine.workingEntry == nil {
            Text(verbatim: understood).font(.footnote).foregroundStyle(Color.studioText)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityIdentifier("speech.understood")
        }
        if engine.needsCheckNote(entry), engine.listeningEntry == nil, engine.workingEntry == nil {
            // 60 integration: Russian dictation missed the speech gate, so the text is a draft to check.
            Text("Check the words: Russian dictation is still learning", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("speech.check-words")
        }
        if engine.firstUse(entry), engine.listeningEntry == nil { examples }
        if showsPrivacy, engine.firstUse(entry) || engine.offerEntry == entry { SpeechPrivacyLine() }
    }

    private var listeningStrip: some View {
        HStack(spacing: 10) {
            let badge = (engine.language == .auto ? engine.detectedLanguage : engine.language)?.badge
            Text(verbatim: badge.map { String(format: voiceText("Listening · %@"), $0) } ?? voiceText("Listening"))
                .font(.caption.weight(.semibold)).foregroundStyle(Color.record)
            LuzLevelMeter(level: Double(engine.level), segments: 8, height: 8).frame(width: 120).accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(verbatim: String(format: "%d:%02d", Int(engine.elapsed) / 60, Int(engine.elapsed) % 60)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("speech.listening")
        .overlay(alignment: .bottomLeading) {
            if !engine.partial.isEmpty {
                Text(verbatim: engine.partial).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                    .offset(y: 18).accessibilityIdentifier("speech.partial")
            }
        }
        .padding(.bottom, engine.partial.isEmpty ? 0 : 18)
    }

    @ViewBuilder private func failureRow(_ failure: SpeechEngine.Failure) -> some View {
        switch failure {
        case .microphone:
            LuzNotice(kind: .caution, symbol: "mic.slash", text: LocalizedStringKey(voiceText("I need the microphone to hear you. You can type anyway.")),
                      actions: [(LocalizedStringKey(voiceText("Open Settings")), { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } })])
                .accessibilityIdentifier("speech.error.mic")
        case .silent:
            note("I didn't hear anything. Speak closer to the iPhone.", id: "speech.error.silent")
        case .noisy:
            note("Too noisy: the song or the room gets in the way. Put on headphones or speak up.", id: "speech.error.noisy")
        case .limit:
            note("30 seconds: I stopped. Say the rest again.", id: "speech.limit")
        case .unknown(let text):
            Text(verbatim: String(format: voiceText("I didn't get “%@”. Try “tempo 90”, “louder drums”, “undo”."), text))
                .font(.footnote).foregroundStyle(Color.studioText).accessibilityIdentifier("speech.error.unknown")
        case .chord(let text):
            Text(verbatim: String(format: voiceText("I didn't find a chord in “%@”. Say, for example: “A minor”."), text))
                .font(.footnote).foregroundStyle(Color.studioText).accessibilityIdentifier("speech.error.chord")
        }
    }

    private func note(_ key: String, id: String) -> some View {
        Text(verbatim: voiceText(key)).font(.footnote).foregroundStyle(Color.studioText)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier(id)
    }

    private func downloading(_ fraction: Double) -> some View {
        let percent = NumberFormatter.localizedString(from: NSNumber(value: fraction), number: .percent)
        return Text(verbatim: String(format: voiceText("The speech model is downloading · %@: you can type meanwhile"), percent))
            .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("speech.pack.progress")
    }

    private var repair: some View {
        Button { engine.store.download() } label: {
            Label { Text(verbatim: String(format: voiceText("The speech model is damaged. Download again · %@"), SpeechBytes.text(engine.store.downloadBytes))) }
                icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.footnote).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("speech.pack.repair")
    }

    @ViewBuilder private var examples: some View {
        let key: String? = switch entry {
        case .assistant: "Say, for example: “make the chorus fuller and add strings”"
        case .commands: "Tap the microphone and say an action, for example “tempo ninety”"
        case .chord: "Say a chord: “D minor seven”, “make it major”, “add the ninth”, “bass E”"
        default: nil
        }
        if let key { Text(verbatim: voiceText(key)).font(.caption).foregroundStyle(Color.muted) }
    }
}

/// "Audio stays on this iPhone" (`speech.privacy`).
struct SpeechPrivacyLine: View {
    var body: some View {
        Label { Text("Audio stays on this iPhone", tableName: "Voice") } icon: { Image(systemName: "lock.circle") }
            .font(.caption).foregroundStyle(Color.muted)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("speech.privacy")
    }
}

enum SpeechBytes {
    static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// The first-download card, opened in place (design §21.1.5): both sizes before anything downloads.
struct SpeechPackOffer: View {
    @Bindable var session: Session
    private var store: SpeechModelStore { session.speech.store }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                cover
                Text("Speech recognition on this iPhone", tableName: "Voice").font(StudioTypography.action).foregroundStyle(Color.studioText)
            }
            Text("Speech is recognised on the phone and the audio goes nowhere. Download the model once.", tableName: "Voice")
                .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(order, id: \.self) { model in choice(model, id: Self.identifier(model)) }
            HStack {
                Button { store.download(); session.speech.offerEntry = nil } label: {
                    Text(verbatim: String(format: voiceText("Download · %@"), SpeechBytes.text(store.bytes(store.model).download)))
                        .font(StudioTypography.action).frame(minHeight: 44)
                }
                .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint).accessibilityIdentifier("speech.pack.download")
                Spacer()
                Button { session.speech.offerEntry = nil } label: { Text("Not now", tableName: "Voice").frame(minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.muted).accessibilityIdentifier("speech.pack.later")
            }
            SpeechPrivacyLine()
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speech.pack.offer")
        .onAppear { if recommended != .fast, store.installedModels.isEmpty { store.model = recommended } }
    }

    /// The speech gate decision (60-G2): Russian dictation recommends "Maximum" on 6 GB iPhones and "Accurate" on
    /// the others; commands recommend "Fast".
    private var recommended: SpeechModel {
        SpeechModelChoice.recommended(for: session.speech.offerEntry, russian: session.speech.russianDictation, deviceMemory: SpeechEngine.deviceMemory)
    }
    private var order: [SpeechModel] {
        SpeechModelChoice.offer(for: session.speech.offerEntry, russian: session.speech.russianDictation, deviceMemory: SpeechEngine.deviceMemory)
    }

    static func identifier(_ model: SpeechModel) -> String {
        switch model {
        case .fast: "speech.pack.fast"
        case .accurate: "speech.pack.accurate"
        case .maximum: "speech.pack.maximum"
        }
    }

    @ViewBuilder private var cover: some View {
        if ArtPlate.exists("speech-pack") {
            Image("speech-pack").resizable().scaledToFill().frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)).accessibilityHidden(true)
        } else {
            Image(systemName: "waveform.circle").font(.system(size: 30)).foregroundStyle(Color.mint).frame(width: 52, height: 52).accessibilityHidden(true)
        }
    }

    private func choice(_ model: SpeechModel, id: String) -> some View {
        let sizes = store.bytes(model)
        let selected = store.model == model
        return Button { store.model = model } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(model.titleKey), tableName: "Voice").font(StudioTypography.action).foregroundStyle(Color.studioText)
                    Text(verbatim: String(format: voiceText("Download %@ · uses %@"), SpeechBytes.text(sizes.download), SpeechBytes.text(sizes.install)))
                        .font(.caption).foregroundStyle(Color.muted)
                    Text(LocalizedStringKey(model.subtitleKey), tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
                    if model != .fast, model == recommended {
                        Text("Recommended for Russian dictation", tableName: "Voice").font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.mint : Color.outline).accessibilityHidden(true)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// "Heard “louder drums” · drums +3 dB" with Undo (design §21.2.3): a 44 pt capsule on glass without
/// `interactive`, inside the studio console; lives 4 s.
struct HeardCommandRow: View {
    @Bindable var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let listener = session.speech.handsFree {
            if let heard = listener.heard { row(heard, listener: listener) }
            else if listener.unsure {
                Text("Didn't catch that; say it again?", tableName: "Voice").font(.footnote).padding(.horizontal, 14).frame(minHeight: 44)
                    .luzGlass().accessibilityIdentifier("speech.heard.unsure")
            } else if listener.trimmedTake {
                Text("The word “stop” was cut from the take", tableName: "Voice").font(.footnote).padding(.horizontal, 14).frame(minHeight: 44)
                    .luzGlass().accessibilityIdentifier("speech.trimmed")
            }
        }
    }

    private func row(_ heard: HandsFreeListener.Heard, listener: HandsFreeListener) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: String(format: voiceText("Heard “%@” · %@"), heard.text, heard.result))
                .font(.footnote).foregroundStyle(.primary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) // 66: hierarchical on glass
                .accessibilityIdentifier("speech.heard")
            if heard.undoable {
                fill("Undo", id: "speech.heard.undo") { listener.undoHeard() }
            }
            if !listener.shownOffOnce, HandsFreeListener.enabled { // 84: next to an action said in the search there is nothing to turn off
                fill("Turn off", id: "speech.heard.off") { HandsFreeListener.setEnabled(false); listener.dismissHeard() }
            }
        }
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 44)
        .luzGlass()
        .transition(reduceMotion || Luz.uiTesting ? .identity : .opacity.combined(with: .move(edge: .bottom)))
        .accessibilityElement(children: .contain)
    }

    private func fill(_ key: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(LocalizedStringKey(key), tableName: "Voice").font(.footnote.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                .background(Color.studioText.opacity(0.10), in: Capsule())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: 22, plate: false))
        .accessibilityIdentifier(id)
    }
}
