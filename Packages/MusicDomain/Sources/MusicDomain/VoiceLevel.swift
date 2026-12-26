import Foundation

// MARK: - 65 · Every voice at a recording's loudness (group B, sound)
//
// A track's fader set the same level for very different voices: the app's recordings are levelled
// to one reference, while the kernel's synths and its built-in voice play 3–18 dB over them at the same
// fader, and the recordings themselves spread ±9 dB on the parts a generator writes. Measured offline:
// every core bank decoded and played through the kernel on the builder's jazz-trio and lo-fi parts
// (the lead line where it is, the chords, the bass line), integrated loudness on full-range speakers
// and through a phone-speaker filter (−24 dB/oct under 200 Hz). A generated lead on the stand-in synth
// sat 11–17 LU over the recorded chords on a phone, and the recorded flute 7 LU under them. On a
// level-matched track (`Track.levelMatched`, set by the generators) the voice plays `trim` dB above the
// fader: the loudness of the median recording on the same part (between full range and the phone where
// they differ), so the fader means the same whatever plays it. The fader itself is never rewritten;
// older songs and the tracks a musician adds keep every voice at its own level.
public enum VoiceLevel {
    /// What a track plays, as the kernel routes it.
    public enum Voice: Equatable, Sendable {
        /// A catalog recording with its bank loaded, or a recorded kit.
        case recording(String)
        /// A sample of the song (a v1 recording, the 808, a kit's pads, a frozen plug-in).
        case sample
        case synth(SynthPatch)
        /// The kernel's built-in voice or kit.
        case builtIn
        case plugin
    }

    /// The voice track `index` plays with `library` (a recording only while its bank is loaded).
    public static func voice(of index: Int, in project: Project, library: SampleLibrary) -> Voice {
        let track = project.tracks[index]
        if track.instrumentPlugin != nil { return .plugin }
        if track.role == .drums {
            if let kit = library.kitBank(track), project.tracks.firstIndex(where: { $0.role == .drums }) == index { return .recording(kit.bank.id) }
            return track.padSamples?.isEmpty == false ? .sample : .builtIn
        }
        if let bank = library.melodicBank(track) { return .recording(bank.id) }
        if track.instrumentSample != nil { return .sample }
        if let synth = track.synth { return .synth(synth) }
        return .builtIn
    }

    /// The part a trim is measured on: the bass line, a single-note line or the chords.
    enum Line { case chords, bass, lead, drums }

    static func line(of index: Int, in project: Project) -> Line {
        switch AudibleArrangement.part(of: index, in: project) {
        case .drums: return .drums
        case .bass: return .bass
        case .chords: return .chords
        case .lead: return .lead
        case .layer: return project.tracks[index].role == .harmony ? .chords : .lead
        }
    }

    /// dB the voice of track `index` plays above its fader on a level-matched track.
    public static func trim(of index: Int, in project: Project, library: SampleLibrary) -> Double {
        switch voice(of: index, in: project, library: library) {
        case .recording(let id):
            return line(of: index, in: project) == .chords ? recordingsOnChords[id] ?? recordings[id] ?? 0 : recordings[id] ?? 0
        case .sample, .plugin: return 0
        case .synth(let patch): return synthTrim(patch, line: line(of: index, in: project))
        case .builtIn: return builtIn[line(of: index, in: project)] ?? 0
        }
    }

    /// Recordings on a single line (a lead, a counter-line, the bass) 1.5 dB or more away from the
    /// median recording, within ±9 dB; the rest play as they are. Measured where the generators play
    /// them (the strings on the rock ballad's sustained lead, a bass on the bass line), else on the lead
    /// line. An upright, bowed or double bass is measured with its phone lift
    /// (`AudibleArrangement.presence`). The kits play as they are: their level follows the pads a beat
    /// plays. 66: the solo cello on a bass line (London jazz, the classical band) from its decoded bank
    /// against the bowed upright on the same notes: 6.5 LU over it, about 2 over the median; it loses
    /// only 1 LU through the phone filter, so it takes no presence lift.
    static let recordings: [String: Double] = [
        // Quiet: the bottom of the flute, the reeds, the slow bows of the violins, the steel guitar.
        "clarinet": 9, "violins": 9, "steel-guitar": 8, "concert-flute": 7.5, "harmonica": 7.5, "organ-church": 5.5, "strings-pizz": 5.5,
        "timpani": 5.5, "ocarina": 5, "trumpet": 5, "sax-alto": 4.5, "upright-arco": 4.5, "electric-overdrive": 1.5, "folk-harp": 2.5,
        "brass-section": 2, "sax-baritone": 2, "sax-tenor": 2, "tuba": 2, "violas": 2, "violin-solo": 2, "bassoon": 1.5, "oboe": 1.5,
        "tubular-bells": 1.5, "upright-piano": 1.5, "upright-pizz": 1.5,
        // Loud: the bright plucked and struck instruments, the grand pianos, the double bass's boom.
        "bass-vintage": -1.5, "concert-marimba": -1.5, "electric-clean": -1.5, "piccolo": -1.5, "strings-tremolo": -1.5, "xylophone": -1.5,
        "hang": -2, "kalimba": -2, "ukulele": -2, "cello-solo": -2, "banjo": -2.5, "hand-chimes": -2.5, "harpsichord": -2.5, "strings-spiccato": -3,
        "trumpet-staccato": -3, "honky-tonk": -3.5, "violin-solo-pizz": -3.5, "grand-steinway": -4, "nylon-guitar-v2": -4.5, "piano-v2": -4.5,
        // 80: the overdrive's new bank plays 1.5 LU over the old one; the recorded power chords about 4.5 LU over three notes of it.
        "electric-power-open": -1.5, "electric-crunch-open": -1.5,
        "electric-muted": -5, "strumstick": -5, "mbira": -5.5, "contrabass": -6, "balafon": -8,
    ]

    /// The instruments generators play chords on, where chords play them otherwise: a soft velocity
    /// layer (the folk harp and the upright piano 11–18 dB under the others, capped), the strings'
    /// slow bows, the spiccato's short strokes (measured on the drill chords).
    static let recordingsOnChords: [String: Double] = [
        "folk-harp": 9, "steel-guitar": 9, "upright-piano": 9, "strings-ensemble": 8.5, "strings-spiccato": 5, "electric-clean": 0,
        "electric-overdrive": -1.5, "kalimba": -1.5, "organ-drawbar": -1.5, "accordion": -2, "grand-steinway": -3, "nylon-guitar-v2": -3,
        "piano-v2": -3, "electric-muted": -5.5,
    ]

    /// The kernel's built-in voice per line, and its kit (−3 dB on full-range speakers, −8 on a phone
    /// against the recorded kits).
    static let builtIn: [Line: Double] = [.lead: -12, .chords: -12.5, .bass: -4, .drums: -4]

    /// Synths per line (lead, chords, bass): the presets and the stand-ins as measured on the jazz,
    /// lo-fi and house parts (within 1.5 dB of each other); any other patch the presets' median.
    static let synths: [(patch: SynthPatch, lead: Double, chords: Double, bass: Double)] = {
        let presets: [(name: String, lead: Double, chords: Double, bass: Double)] = [
            ("Pluck", -8.5, -8.5, -3), ("Soft lead", -12, -13.5, -4.5), ("Synth bass", -10, -12, -6), ("Warm pad", -11, -13.5, -8),
        ]
        return presets.compactMap { row in SynthPatch.presets.first { $0.name == row.name }.map { ($0.patch, row.lead, row.chords, row.bass) } }
            + [(AudibleArrangement.bassSynth, -10, -11.5, -6), (AudibleArrangement.leadSynth, -16.5, -18, -11.5),
               (AudibleArrangement.struckSynth, -9, -8, -5), (AudibleArrangement.padSynth, -12, -13.5, -8.5)]
    }()

    static func synthTrim(_ patch: SynthPatch, line: Line) -> Double {
        let row = synths.first { $0.patch == patch }
        switch line {
        case .bass: return row?.bass ?? -6
        case .chords: return row?.chords ?? -12.5
        case .lead, .drums: return row?.lead ?? -10.5
        }
    }
}

public extension VoiceLevel {
    /// The level the kernel plays for a fader or a level lane at `level` dB with `trim`: within the
    /// kernel's range (−60…+6 dB), and a fader at off (−61) stays off.
    static func playing(_ level: Double, trim: Double) -> Double {
        guard trim != 0, level > -61 else { return level }
        return min(6, max(-60, level + trim))
    }
}

public extension Project {
    /// 65 · The dB each track plays above its fader: its voice's `VoiceLevel.trim` on a level-matched
    /// track, 0 on every other (an older song plays exactly as before).
    func voiceTrims(_ library: SampleLibrary) -> [Double] {
        tracks.indices.map { tracks[$0].levelMatched == true ? VoiceLevel.trim(of: $0, in: self, library: library) : 0 }
    }

    /// 65 · The level each track's fader plays at in the kernel: the fader with its voice's trim
    /// (`voiceTrims`, `VoiceLevel.playing`); the fader itself in an older song.
    func playingGains(trims: [Double]) -> [Double] {
        tracks.indices.map { VoiceLevel.playing(tracks[$0].gain, trim: $0 < trims.count ? trims[$0] : 0) }
    }
}
