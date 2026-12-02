import SwiftUI

/// 59 · Third-party notices (Settings › About La Grilla). The chords mode of Voice → MIDI runs a
/// C++ port of Spotify's Basic Pitch (Apache License 2.0) with nnAudio's constant-Q layer (MIT);
/// Apache 2.0 §4 asks for the licence and the NOTICE's attribution where third-party notices
/// appear, so the whole text ships in the app (`Resources/Acknowledgements/BasicPitch-NOTICE.txt`,
/// a copy of `scripts/voice/BASIC_PITCH_NOTICE.txt`) and opens here.
enum ThirdPartyNotice {
    /// The attribution line under the recordings' credits.
    static let basicPitchCredit = "Basic Pitch © 2022 Spotify AB, Apache License 2.0 · nnAudio, MIT License"

    /// The bundled notice from its "Basic Pitch" heading on (the file's first lines are a note to
    /// developers); the credit line when the file is missing.
    static var basicPitchText: String {
        guard let url = Bundle.main.url(forResource: "BasicPitch-NOTICE", withExtension: "txt", subdirectory: "Acknowledgements"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return basicPitchCredit }
        guard let start = text.range(of: "\nBasic Pitch\n") else { return text }
        return String(text[text.index(after: start.lowerBound)...])
    }
}

/// The full notice, scrollable and selectable.
struct ThirdPartyNoticeView: View {
    private let text = ThirdPartyNotice.basicPitchText

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .font(.footnote.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .navigationTitle("Open-source notices")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.notices.text")
    }
}
