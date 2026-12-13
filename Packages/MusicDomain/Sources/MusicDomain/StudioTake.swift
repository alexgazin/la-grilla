import Foundation

// MARK: - 70 · Studio version (ACE-Step 1.5 through the La Grilla server)
//
// The song as the app plays it is rendered, sent through our server to ACE-Step 1.5 ("cover") on
// fal.ai, and comes back as a studio-sounding recording in the same tempo and key. Two strengths:
// "Close to mine" keeps the notes and the arrangement; "Freer" lets the model play it more its own
// way. "Keep" puts the result on its own audio track ("Studio version") and mutes the rest, so the
// song plays it; unmuting brings the original back. Everything here is pure: the request body, the
// words the model gets, and the placement.

public enum StudioTake {
    /// How far the model may move away from the song.
    public enum Strength: String, CaseIterable, Codable, Sendable, Identifiable {
        case close, free
        public var id: String { rawValue }
        /// ACE-Step's `cover_strength`: lower keeps more of the source.
        public var cover: Double { self == .close ? 0.5 : 0.8 }
        public var title: String { self == .close ? "Close to mine" : "Freer" }
        public var detail: String {
            self == .close ? "Keeps your chords, melody and parts; makes them sound recorded."
                : "Fuller and more alive; the notes may move away from yours."
        }
    }

    /// The name of the track a kept studio version plays on.
    public static let trackName = "Studio version"
    /// Who made it, for the AI label.
    public static let provider = "ACE-Step 1.5 · fal.ai"
    /// The longest song sent (fal caps a cover at 10 minutes; the app caps lower).
    public static let maximumSeconds = 360.0

    /// "G minor" as ACE-Step writes a key.
    public static func keyScale(_ project: Project) -> String {
        let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        let root = names[((project.keyRoot % 12) + 12) % 12]
        return root + (project.minor ? " minor" : " major")
    }

    /// The genre in the model's words.
    public static func style(_ genre: BeatPreset.Genre?) -> String {
        switch genre {
        case .trap, .drill: "modern trap beat, deep 808 bass, crisp hi-hats"
        case .boomBap, .westCoast: "boom bap hip hop, dusty swung live drums, warm sampled chords"
        case .lofi: "lofi hip hop, mellow keys, soft drums, tape warmth"
        case .phonk: "phonk, cowbell, heavy bass"
        case .rnb: "smooth R&B, warm keys, round bass, laid-back drums"
        case .pop: "modern chart pop, polished bright production, punchy drums"
        case .house, .garage: "house, four on the floor kick, groovy bass"
        case .techno: "techno, driving kick, hypnotic synths"
        case .dnb: "drum and bass, fast breakbeats, deep sub bass"
        case .bass, .electro, .synthwave, .chiptune: "electronic, analog synths, punchy drums"
        case .reggaeton: "reggaeton, dembow rhythm"
        case .afro: "afrobeats, percussive groove, warm guitars"
        case .jersey: "jersey club, bouncy kicks"
        case .funk: "funk band, tight live drums, slap bass, rhythm guitar"
        case .rock: "rock band, live drums, overdriven amp guitars, picked bass"
        case .jazz: "jazz combo, brushed drums, upright bass, warm piano"
        case .world, .acoustic: "acoustic live band, hand percussion, natural room"
        case nil: "live band"
        }
    }

    /// The words the model gets: genre, the instruments the song really has, tempo feel, and the
    /// fixed "studio recording, instrumental" (no vocals: the song has none yet).
    public static func prompt(_ project: Project, words: String = "") -> String {
        let heavy = project.tracks.contains { ($0.studioSound ?? "").contains("overdrive") || ($0.studioSound ?? "").contains("distort") }
        var parts = [style(AutoMix.genre(of: project, words: words))]
        if heavy { parts.append("high-gain distorted guitars") }
        var names: [String] = []
        for track in project.tracks where !track.mute && !track.clips.isEmpty {
            let name = track.displayName.lowercased()
            if !name.isEmpty, !names.contains(name), names.count < 6 { names.append(name) }
        }
        if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        parts.append("professional studio recording, real instruments, wide stereo mix, instrumental")
        return String(parts.joined(separator: ", ").prefix(600))
    }

    /// The body of `POST /fal/studio` for an uploaded render.
    public static func request(_ project: Project, sourceURL: String, strength: Strength, words: String = "", seed: Int? = nil) -> [String: Any] {
        var body: [String: Any] = [
            "source_audio_url": sourceURL,
            "prompt": prompt(project, words: words),
            "cover_strength": strength.cover,
            "bpm": Int(min(300, max(30, project.bpm.rounded()))),
            "key_scale": keyScale(project),
        ]
        if let seed { body["seed"] = seed }
        return body
    }

    /// True when the song can be sent: it has notes or audio and is not too long.
    public static func canSend(_ project: Project) -> Bool {
        let seconds = AudioTrackEditing.seconds(ticks: project.length, bpm: project.bpm)
        let filled = Set(project.patterns.filter { !$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty }.map(\.id))
        let playing = project.tracks.contains { track in track.clips.contains { filled.contains($0.patternID) || $0.sourceAssetID != nil } }
            || (project.audioTracks ?? []).contains { !$0.clips.isEmpty }
        return playing && seconds <= maximumSeconds
    }

    /// The track a kept studio version plays on, if the song has one.
    public static func track(in project: Project) -> AudioTrack? {
        project.audioTracks?.first { $0.clips.contains { clip in (project.audioAssets ?? []).first { $0.id == clip.assetID }?.origin == .studio } }
    }

    /// "Keep": the recording goes on the "Studio version" track (replacing an earlier one), every
    /// other track is muted so the song plays it, and unused recordings are dropped. One edit.
    @discardableResult
    public static func place(_ record: AudioAssetRecord, name: String = trackName, in project: inout Project) throws -> UUID {
        guard record.origin == .studio else { throw MusicError.invalidProject }
        let trackID: UUID
        if let existing = track(in: project), let index = project.audioTracks?.firstIndex(where: { $0.id == existing.id }) {
            trackID = existing.id
            project.audioTracks![index].clips = []
        } else {
            trackID = try AudioTrackEditing.addTrack(named: name, kind: .instrument, input: .stereo, to: &project)
        }
        AudioTrackEditing.removeUnusedTakes(&project)
        try AudioTrackEditing.place(record, on: trackID, at: 0, latency: 0, in: &project)
        for index in project.tracks.indices { project.tracks[index].mute = true }
        for index in (project.audioTracks ?? []).indices { project.audioTracks![index].mute = project.audioTracks![index].id != trackID }
        return trackID
    }
}
