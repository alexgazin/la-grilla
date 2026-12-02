import Foundation

// MARK: - 60 · `--vocal-fixture=<name>`: a take analysis without a microphone (design §16; group H)
//
// UI tests open the vocal studio on a song with a take (`--audio-fixture=take`, group A) and ask for
// the analysis by name instead of running pYIN on it: notes and frames of a known shape, and the song
// changes the case needs (a handpan scale, no chords, words in the first part).

public enum VocalFixture {
    public static let names = ["off-key", "drift", "vibrato", "handpan-kurd", "no-chords", "lyrics", "silence", "noisy", "polyphonic"]
    /// The lyrics of the "lyrics" case: eight syllables over six notes ("2 extra").
    public static let lyrics = "на ре ке ты\nи я сон да"

    /// Pitches (fractional MIDI) of the case's notes, half a second apart from 0.2 s. The first note
    /// of "off-key" is E4 sung 32 cents sharp (design §16: "+32").
    static func pitches(_ name: String) -> [Double] {
        switch name {
        case "silence", "polyphonic": []
        case "handpan-kurd": [62.2, 65.3, 67.0, 69.1, 70.4, 72.0, 74.2, 72.1]
        case "lyrics": [64.0, 65.1, 67.0, 69.0, 67.2, 64.1]
        default: [64.32, 67.0, 65.1, 62.4, 64.0, 60.2, 62.0, 64.1]
        }
    }

    /// The analysis the case stands for, for a take of `seconds`.
    public static func analysis(_ name: String, seconds: Double, assetID: UUID) -> VoiceTakeAnalyzer.Result {
        let count = max(1, Int(seconds * VoiceTakeFrames.framesPerSecond))
        var f0 = [Float](repeating: 0, count: count), voiced = f0, rms = [Float](repeating: 0.0005, count: count)
        var notes: [SungNote] = [], onsets: [VoiceTakeOnset] = []
        let confidence = name == "noisy" ? 0.3 : 0.92
        for (index, pitch) in pitches(name).enumerated() {
            let onset = 0.2 + 0.5 * Double(index), duration = 0.42
            guard onset + duration <= seconds else { break }
            notes.append(SungNote(id: StableID.uuid("vocal-fixture|\(name)|\(assetID.uuidString)|\(index)"), onset: onset, duration: duration, pitch: pitch,
                                  confidence: confidence))
            onsets.append(VoiceTakeOnset(time: Float(onset), strength: 2, peakDB: -12, highRatio: index % 2 == 0 ? 0.3 : 0.05, zcr: 1500, decay: 0.05))
            for k in VoiceTakeFrames.frame(onset)..<min(count, VoiceTakeFrames.frame(onset + duration)) {
                let t = Double(k) / VoiceTakeFrames.framesPerSecond - onset
                var midi = pitch
                if name == "drift" { midi += 0.3 * (t / duration - 0.5) }
                if name == "vibrato" { midi += 0.4 * sin(2 * Double.pi * 5.8 * t) }
                f0[k] = Float(440 * pow(2, (midi - 69) / 12)); voiced[k] = Float(confidence); rms[k] = 0.2
            }
        }
        if name == "polyphonic" { for k in 0..<count { rms[k] = 0.2; voiced[k] = 0.1 } }
        let frames = VoiceTakeFrames(f0: f0, voiced: voiced, rms: rms, onsets: onsets)
        return VoiceTakeAnalyzer.Result(notes: notes, frames: frames, quality: VoiceTakeAnalyzer.quality(notes: notes, frames: frames))
    }

    /// The song changes the case needs: D Kurd, no chords, or words in the first part.
    public static func prepare(_ name: String, project: inout Project) {
        switch name {
        case "handpan-kurd":
            if let kurd = ScaleCatalog.kind("kurd") { project.keyRoot = 2; project.minor = true; project.scale = kurd.pitchSet() }
        case "no-chords":
            if !project.tracks.isEmpty { project.tracks[0].clips = [] }
        case "lyrics":
            if !project.sections.isEmpty { project.sections[0].lyrics = lyrics }
        default: break
        }
    }
}
