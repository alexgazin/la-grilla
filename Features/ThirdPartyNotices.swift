import SwiftUI
import MusicDomain

/// 59 · Third-party notices (Settings › About La Grilla). The chords mode of Voice → MIDI runs a
/// C++ port of Spotify's Basic Pitch (Apache License 2.0) with nnAudio's constant-Q layer (MIT);
/// Apache 2.0 §4 asks for the licence and the NOTICE's attribution where third-party notices
/// appear, so the whole text ships in the app (`Resources/Acknowledgements/BasicPitch-NOTICE.txt`,
/// a copy of `scripts/voice/BASIC_PITCH_NOTICE.txt`) and opens here.
///
/// 60 · The vocal studio's renderers are vendored code too: WORLD (modified BSD; compiled in behind
/// its quality gate, which it missed in build 60, so our own TD-PSOLA renders every edit) and
/// Signalsmith Stretch with signalsmith-linear (MIT, note lengths). Both are in the binary and both
/// licences ask for their notice in its documentation, so `WORLD-NOTICE.txt` and
/// `SignalsmithStretch-NOTICE.txt` ship next to Basic Pitch's and open on the same page (group T).
enum ThirdPartyNotice {
    /// The attribution line under the recordings' credits.
    static let basicPitchCredit = "Basic Pitch © 2022 Spotify AB, Apache License 2.0 · nnAudio, MIT License"
    /// 60: the attribution lines of the vocal studio's renderers.
    static let worldCredit = "WORLD © 2010 M. Morise, modified BSD License"
    static let signalsmithCredit = "Signalsmith Stretch © 2022 Geraint Luff / Signalsmith Audio Ltd., MIT License"
    /// 60 · Voice 2.0 (group G): speech recognition (whisper.cpp and ggml, the Whisper weights, MIT) and the guide
    /// singer's CMU Pronouncing Dictionary subset (BSD-style), `SpeechRecognition-NOTICE.txt`.
    static let speechCredit = "whisper.cpp and ggml © 2023–2026 The ggml authors, MIT License · OpenAI Whisper © 2022 OpenAI, MIT License"
    /// 61 · Stems (group T): the model card, honest about the training data the authors did not disclose (manager
    /// decision); group S's `HTDemucs-NOTICE.txt` carries the Demucs MIT licence (no demucs.cpp code is used).
    static let stemsCredit = StemsModel.credit
    /// 68: the drummers' phrases Claude's songs play (`Resources/Phrases/LICENSE-GMD.txt`, CC BY 4.0).
    static let grooveCredit = "Groove MIDI Dataset, Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove"
    /// 68: the guitar comping of Claude's songs is GuitarSet's players (CC BY 4.0), `GuitarSet-NOTICE.txt`.
    static let guitarSetCredit = "GuitarSet, Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello, NYU MARL, CC BY 4.0, https://guitarset.weebly.com"

    /// The bundled notice from its "Basic Pitch" heading on (the file's first lines are a note to
    /// developers); the credit line when the file is missing.
    static var basicPitchText: String { notice("BasicPitch-NOTICE", heading: "Basic Pitch", fallback: basicPitchCredit) }

    /// 60: every notice, in order, separated by a rule.
    static var allText: String {
        [basicPitchText,
         notice("WORLD-NOTICE", heading: "WORLD", fallback: worldCredit),
         notice("SignalsmithStretch-NOTICE", heading: "Signalsmith Stretch", fallback: signalsmithCredit),
         notice("SpeechRecognition-NOTICE", heading: "whisper.cpp and ggml", fallback: speechCredit),
         notice("HTDemucs-NOTICE", heading: "Demucs and HTDemucs v4", fallback: stemsCredit),
         notice("LICENSE-GMD", heading: grooveCredit, fallback: grooveCredit, folder: "Phrases"),
         notice("GuitarSet-NOTICE", heading: "GuitarSet", fallback: guitarSetCredit)]
            .joined(separator: "\n\n" + String(repeating: "=", count: 80) + "\n\n")
    }

    /// A bundled notice from the line `heading` on, or `fallback` when the file is missing.
    static func notice(_ name: String, heading: String, fallback: String, folder: String = "Acknowledgements") -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: folder),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return fallback }
        guard let start = text.range(of: "\n" + heading + "\n") else { return text }
        return String(text[text.index(after: start.lowerBound)...])
    }
}

/// The full notices, scrollable and selectable.
struct ThirdPartyNoticeView: View {
    private let text = ThirdPartyNotice.allText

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
