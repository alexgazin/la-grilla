import SwiftUI
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.6): Settings › Voice, in simple and full mode. The speech model (state,
/// Fast/Accurate with both sizes), the language, hands-free with its rules, what it understands, privacy, and
/// removing the model.
private func voiceText(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Settings › Voice") }

struct VoiceSettingsView: View {
    @Bindable var session: Session
    @State private var model: SpeechModel = .fast
    @State private var language: VoiceLanguage = .auto
    @State private var handsFree = false
    @State private var confirmRemove = false
    private var engine: SpeechEngine { session.speech }
    private var store: SpeechModelStore { engine.store }

    var body: some View {
        List {
            Section { ArtPlate(asset: "speech-hero", height: 120).listRowInsets(EdgeInsets()) }
            Section { packRow } header: { Text("Speech recognition", tableName: "Voice") }
            Section {
                StudioSegments(title: LocalizedStringKey(voiceText("Model")), selection: $model,
                               options: SpeechModel.offered(deviceMemory: SpeechEngine.deviceMemory).map { ($0, LocalizedStringKey(voiceText($0.titleKey))) },
                               identifier: "speech.settings.model")
                Text(verbatim: String(format: voiceText("Download %@ · uses %@"), SpeechBytes.text(store.bytes(model).download), SpeechBytes.text(store.bytes(model).install)))
                    .font(.caption).foregroundStyle(Color.muted)
            } header: { Text("Model", tableName: "Voice") }
            Section {
                StudioSegments(title: LocalizedStringKey(voiceText("Language")), selection: $language,
                               options: [(VoiceLanguage.auto, LocalizedStringKey(voiceText("Auto"))), (.ru, LocalizedStringKey(voiceText("Russian"))), (.en, LocalizedStringKey(voiceText("English")))],
                               identifier: "speech.settings.language")
            } header: { Text("Language", tableName: "Voice") }
            Section {
                Toggle(isOn: $handsFree) { Text("Hands-free", tableName: "Voice") }.accessibilityIdentifier("speech.settings.hands-free")
            } footer: {
                Text("I listen only with headphones, while the song plays or records and for 30 seconds after. Short commands, no wake word. Uses battery while listening.", tableName: "Voice")
            }
            Section {
                NavigationLink { VoiceCommandsView() } label: { Text("What I understand", tableName: "Voice") }
                    .accessibilityIdentifier("speech.settings.commands")
            }
            Section {
                Text("Audio stays on this iPhone: speech is recognised on the phone and forgotten right away. Claude gets only text, and only when you ask Claude.", tableName: "Voice")
                    .font(.footnote).accessibilityIdentifier("speech.settings.privacy")
                Text("Speech is recognised on the iPhone by an open model, Whisper (MIT); the audio never leaves the phone; the model composes nothing.", tableName: "Voice")
                    .font(.caption).foregroundStyle(Color.muted)
            } header: { Text("Privacy", tableName: "Voice") }
            Section {
                Button(role: .destructive) { confirmRemove = true } label: { Text("Remove the model", tableName: "Voice").frame(minHeight: 44) }
                    .disabled(store.state != .ready && store.state != .damaged)
                    .accessibilityIdentifier("speech.settings.remove")
            }
        }
        .luzForm()
        .navigationTitle(Text("Voice", tableName: "Voice"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.voice.screen")
        .onAppear { model = store.model; language = engine.language; handsFree = HandsFreeListener.enabled }
        .onChange(of: model) { _, value in store.model = value }
        .onChange(of: language) { _, value in engine.language = value }
        .onChange(of: handsFree) { _, value in HandsFreeListener.setEnabled(value) }
        .onReceive(NotificationCenter.default.publisher(for: .handsFreeChanged)) { _ in handsFree = HandsFreeListener.enabled }
        .confirmationDialog(Text(verbatim: String(format: voiceText("Remove the speech model? Frees %@. You can still type."), SpeechBytes.text(store.installBytes))),
                            isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(role: .destructive) { store.remove() } label: { Text("Remove the model", tableName: "Voice") }
            Button(role: .cancel) {} label: { Text("Cancel", tableName: "Voice") }
        }
    }

    @ViewBuilder private var packRow: some View {
        HStack(spacing: 12) {
            if ArtPlate.exists("speech-pack") {
                Image("speech-pack").resizable().scaledToFill().frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: String(format: voiceText(modelLineKey), SpeechBytes.text(store.installBytes)))
                    .font(.body)
                Text(verbatim: stateText).font(.caption).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
            packAction
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speech.settings.pack")
    }

    private var modelLineKey: String {
        switch store.model {
        case .fast: "Fast model · %@ on iPhone"
        case .accurate: "Accurate model · %@ on iPhone"
        case .maximum: "Maximum model · %@ on iPhone"
        }
    }

    private var stateText: String {
        switch store.state {
        case .ready: voiceText("Ready")
        case .downloading(let fraction): String(format: voiceText("Downloading · %@"), NumberFormatter.localizedString(from: NSNumber(value: fraction), number: .percent))
        case .damaged: String(format: voiceText("The speech model is damaged. Download again · %@"), SpeechBytes.text(store.downloadBytes))
        case .missing: String(format: voiceText("Download %@ · uses %@"), SpeechBytes.text(store.downloadBytes), SpeechBytes.text(store.installBytes))
        case .failed: voiceText("The model downloads once you're back online")
        }
    }

    @ViewBuilder private var packAction: some View {
        switch store.state {
        case .missing: Button { store.download() } label: { Text("Download", tableName: "Voice").frame(minHeight: 44) }.accessibilityIdentifier("speech.settings.download")
        case .damaged: Button { store.download() } label: { Text("Repair", tableName: "Voice").frame(minHeight: 44) }
        case .failed: Button { store.download() } label: { Text("Retry", tableName: "Voice").frame(minHeight: 44) }
        case .downloading: Button { store.cancel() } label: { Text("Cancel", tableName: "Voice").frame(minHeight: 44) }
        case .ready: EmptyView()
        }
    }
}

/// "What I understand" (design §21.6, the §21.2.1 table): 8 commands and what they do.
struct VoiceCommandsView: View {
    private let rows: [(String, String)] = [
        ("“stop”", "Stops playing or recording"), ("“play”", "Plays from the playhead"),
        ("“again”, “from the top”", "Back to the start of the part or loop, and plays"), ("“record”", "Records on the selected track from the next bar"),
        ("“tempo 90”", "The song's tempo, one Undo"), ("“louder drums”, “softer bass”", "±3 dB on a part: drums, bass, chords, melody, voice"),
        ("“undo”, “redo”", "Undo and redo"), ("“stop listening”", "Turns hands-free off"),
    ]
    var body: some View {
        List {
            Section {
                ForEach(rows, id: \.0) { command, meaning in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LocalizedStringKey(command), tableName: "Voice").font(.body.weight(.semibold))
                        Text(LocalizedStringKey(meaning), tableName: "Voice").font(.footnote).foregroundStyle(Color.muted)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("While a vocal records, only “stop” and “again” work: the other words belong to the take.", tableName: "Voice")
            }
        }
        .luzForm()
        .navigationTitle(Text("What I understand", tableName: "Voice"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
