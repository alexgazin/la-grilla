import Foundation

// MARK: - 65 · Every part of a generated song is heard (group B, sound)
//
// Andrey: generated songs "only write drums and keys". The bass and the lead were written; they were
// not heard. A part the generator leaves without a sound plays the kernel's built-in voice, two sine
// partials: under a phone-speaker filter (−24 dB/oct below 200 Hz) the derived bass measured 18–35 LU
// under the chords (down to −65 LUFS against −31) and the builder's bass line 8–13 LU under, while the lead,
// the same sine voice at −11 dB in the chords' register, sat 6–9 LU under them. A pack-only instrument
// without its pack fell to that voice too. `finish` runs last in every generator: soundless parts get
// a synth of their role (the kernel plays a track's synth only when no recording plays, so a recording
// that loads still wins), and the parts start from one level table.
public enum AudibleArrangement {
    /// What a track is in the arrangement.
    public enum Part: Equatable, Sendable {
        case chords, bass, lead, drums
        /// A second chord track or a second melody (a pad, a counter line).
        case layer
    }

    /// Role levels of a generated song, dB, for level-matched voices (`VoiceLevel`: every voice at a
    /// recording's loudness, so the table holds whatever plays a part). A single line plays about 5 LU
    /// under chords at the same fader, a bass about level with them on full-range speakers and 4 LU
    /// under them on a phone. Measured offline with the app's banks on 24 builder songs: the lead 7 dB
    /// over the chords sits about 2 LU over them (0…+4 in 21 on a phone, 18 on full range; −2…+4.5 in
    /// all), the bass 2 dB over them about −2 LU on a phone (−3…+2 in 21); the drums and second parts
    /// keep the levels they had.
    public static let levels: [Part: Double] = [.drums: -6, .chords: -10, .bass: -8, .lead: -3, .layer: -12]

    /// The levels for voices at their own loudness: the parts a backing adds to an older song whose
    /// chords play the built-in voice or a synth (`playsAtRecordingLevel`). Measured through a
    /// phone-speaker filter with the stand-in synths against the kernel's chord voice: the lead 2–4 LU
    /// over the chords, the bass 3–6 under them.
    public static let nativeLevels: [Part: Double] = [.drums: -6, .chords: -10, .bass: -5, .lead: -6, .layer: -12]

    /// The bass stand-in: a filtered saw whose harmonics reach a phone speaker (near the app's "Synth
    /// bass"; the stand-ins differ from the presets, so `isStandIn` never takes a musician's patch).
    public static let bassSynth = SynthPatch(wave: .saw, cutoff: 0.42, resonance: 0.45, attack: 0.003, decay: 0.2, sustain: 0.6, release: 0.08)
    /// The lead stand-in: a hollow square lead that stands apart from the chords' voice.
    public static let leadSynth = SynthPatch(wave: .square, cutoff: 0.62, resonance: 0.2, attack: 0.008, decay: 0.35, sustain: 0.75, release: 0.18)
    /// Keys, guitars, mallets and plucked strings: a struck tone that decays.
    public static let struckSynth = SynthPatch(wave: .saw, cutoff: 0.55, resonance: 0.15, attack: 0.003, decay: 0.8, sustain: 0.3, release: 0.3)
    /// Strings, voices and pads under chords: a slow saw pad (near the app's "Warm pad").
    public static let padSynth = SynthPatch(wave: .saw, cutoff: 0.55, resonance: 0.15, attack: 0.3, decay: 0.8, sustain: 0.75, release: 0.9)

    /// True for a stand-in synth: not a sound of the track's own, so a recorded instrument chosen later
    /// (the genre's, in `SoundDefaults.applyGenreInstruments`) takes its place.
    public static func isStandIn(_ patch: SynthPatch?) -> Bool {
        patch.map { [bassSynth, leadSynth, struckSynth, padSynth].contains($0) } ?? false
    }

    /// The part of track `index`: the drums, the bass (the derived bass, the 808 or a melody named
    /// bass), the first chord track, the first other melody (the lead), or a layer.
    public static func part(of index: Int, in project: Project) -> Part {
        let track = project.tracks[index]
        switch track.role {
        case .drums: return .drums
        case .bass: return .bass
        case .harmony: return project.tracks.firstIndex { $0.role == .harmony } == index ? .chords : .layer
        case .melody:
            if track.name == BeatMachine.bassTrackName || SongEditParser.isBassName(track.name) { return .bass }
            return InstrumentTargets.melodies(project).first == index ? .lead : .layer
        }
    }

    /// True while the track would play the kernel's built-in voice: no sample, synth or plug-in, and
    /// no catalog instrument with a bank in the app (none, an id this build does not know, or a
    /// pack-only instrument, which plays only while its pack is installed).
    public static func playsBuiltInVoice(_ track: Track) -> Bool {
        guard track.role != .drums, track.instrumentSample == nil, track.synth == nil, track.instrumentPlugin == nil else { return false }
        guard let entry = InstrumentCatalog.entry(track.studioSound) else { return true }
        return entry.core == nil
    }

    /// The synth that stands in for a track that would play the built-in voice, or nil to leave it:
    /// a pack-only instrument gets its family's synth; a bass, a lead or a melody layer with no sound
    /// gets its part's; a second chord track a pad. The first chord track keeps the classic chord
    /// voice (heard fine on a phone: it loses about 1 dB there).
    public static func standIn(for index: Int, in project: Project) -> SynthPatch? {
        let track = project.tracks[index]
        guard track.locked != true, playsBuiltInVoice(track) else { return nil }
        let part = part(of: index, in: project)
        let sustained: (Part) -> SynthPatch = { $0 == .chords || ($0 == .layer && track.role == .harmony) ? padSynth : leadSynth }
        if let entry = InstrumentCatalog.entry(track.studioSound) {
            if part == .bass { return bassSynth }
            switch entry.family {
            case .bass: return bassSynth
            case .keys, .guitar, .plucked, .mallets, .world: return struckSynth
            case .strings, .brass, .woodwinds, .voices, .synth: return sustained(part)
            case .drumKit, .percussion: return nil
            }
        }
        // A melody track with nothing on it plays nothing: it keeps its sound.
        if track.role == .melody, track.clips.isEmpty { return nil }
        switch part {
        case .bass: return bassSynth
        case .lead: return leadSynth
        case .layer: return sustained(.layer)
        case .chords, .drums: return nil
        }
    }

    /// Gives each track that would play the built-in voice its stand-in (`standIn(for:in:)`), among
    /// `tracks` (all of them when nil). Returns the tracks it voiced.
    @discardableResult
    public static func voice(_ project: inout Project, tracks: Set<UUID>? = nil) -> Set<UUID> {
        var voiced: Set<UUID> = []
        for index in project.tracks.indices where tracks?.contains(project.tracks[index].id) ?? true {
            if let patch = standIn(for: index, in: project) { project.tracks[index].synth = patch; voiced.insert(project.tracks[index].id) }
        }
        return voiced
    }

    /// True when the song's first chord track plays at a recording's level: level-matched, a catalog
    /// instrument with a bank in the app or a sample. A backing level-matches the voices it chooses only
    /// then; in a song whose chords play the built-in voice or a synth every voice keeps its own level.
    public static func playsAtRecordingLevel(_ project: Project) -> Bool {
        guard let chords = project.tracks.first(where: { $0.role == .harmony }) else { return true }
        return chords.levelMatched == true || chords.instrumentSample != nil || InstrumentCatalog.entry(chords.studioSound)?.core != nil
    }

    /// Level-matches the voices of `tracks` (all of them when nil; `Track.levelMatched`, `VoiceLevel`):
    /// the tracks whose sound a generator chose. Locked tracks keep theirs.
    public static func match(_ project: inout Project, tracks: Set<UUID>? = nil) {
        for index in project.tracks.indices where project.tracks[index].locked != true && (tracks?.contains(project.tracks[index].id) ?? true) {
            project.tracks[index].levelMatched = true
        }
    }

    /// Recordings that keep most of their sound under 200 Hz, where a phone speaker plays nothing: the
    /// pizzicato upright bass, the bass of most acoustic bands (lo-fi, jazz, boom bap, bossa, folk).
    /// Measured offline with the app's banks, at the same fader, against the grand piano's chords:
    /// level with them on full-range speakers, 9 LU under them through the phone filter, where the
    /// finger, flatwound and vintage basses sit 0–3 LU under. 65: the double bass (tango, the
    /// orchestra) and the bowed upright lose 11 dB there. 66: the solo cello on a bass line loses 1 LU,
    /// like the electric basses, and the lift would raise its bow 5 LU everywhere: it is not one of them.
    public static let darkOnPhone: Set<String> = ["upright-pizz", "contrabass", "upright-arco"]

    /// Their lift on a bass part: the growl (500 Hz) and the attack (1.5 kHz), +6 dB each. Measured on
    /// the builder's lo-fi, jazz and boom-bap songs: +4.5–5 LU on a phone (the bass −8…−2 → −4…+3 LU
    /// against the chords), about +1 LU on full-range speakers; nothing changes under 100 Hz.
    public static let presence: StudioEQ = {
        var eq = StudioEQ()
        eq.bands[1] = EQBand(.bell, 500, 6, 0.8)
        eq.bands[2] = EQBand(.bell, 1500, 6, 0.8)
        eq.bands[0].enabled = false; eq.bands[3].enabled = false
        return eq
    }()

    /// Gives a bass part that plays a `darkOnPhone` recording the `presence` lift, among `tracks`
    /// (all of them when nil). A track with an equalizer of its own, or a locked one, keeps its sound.
    public static func present(_ project: inout Project, tracks: Set<UUID>? = nil) {
        for index in project.tracks.indices where tracks?.contains(project.tracks[index].id) ?? true {
            let track = project.tracks[index]
            guard track.locked != true, track.equalizer == nil, let sound = track.studioSound, darkOnPhone.contains(sound),
                  part(of: index, in: project) == .bass else { continue }
            project.tracks[index].equalizer = presence
        }
    }

    /// Sets the level of each track by its part (all of them when `tracks` is nil): `levels` for
    /// level-matched voices, else `nativeLevels`. Locked tracks keep theirs.
    public static func balance(_ project: inout Project, tracks: Set<UUID>? = nil, matched: Bool = true) {
        let parts = project.tracks.indices.map { part(of: $0, in: project) }
        for index in project.tracks.indices where project.tracks[index].locked != true && (tracks?.contains(project.tracks[index].id) ?? true) {
            if let level = (matched ? levels : nativeLevels)[parts[index]] { project.tracks[index].gain = level }
        }
    }

    /// A freshly generated song: stand-ins, the phone lift, level-matched voices, then the level table
    /// on every track.
    public static func finish(_ project: inout Project) {
        voice(&project)
        present(&project)
        match(&project)
        balance(&project)
    }

    /// The tracks of `project` that `before` did not have (the ones a generator added to a song).
    public static func added(_ project: Project, since before: Project) -> Set<UUID> {
        Set(project.tracks.map(\.id)).subtracting(before.tracks.map(\.id))
    }
}
