import AudioDSP
import Foundation

// MARK: - 65 · Instrument realism (engineer T)
//
// The kernel's per-track realism (`lg_track_realism`) and the per-instrument values behind it, all
// chosen here from the catalog; Claude and the UI never set DSP numbers.
//
// - Width: a stereo pack (LGS3 STEREO) plays its recorded stereo on every track. Until 65 the
//   kernel played its mean of L and R, so this is a fix that changes how a song with an installed
//   stereo pack sounds (its mono sum stays the same). Core banks are mono: nothing changes there.
// - The rest is new playing and only for the tracks that play with realism (`plays(_:)`): the
//   voices a generator chose (`Track.levelMatched`, build 65) and the instruments the musician picks
//   for a track from 65 on (`Track.instrumentRealism`). Older songs keep their sound.
//   · keySpread: a keyboard, harp or mallet spreads low left to high right; a string or brass
//     section seen from the hall puts the high voices left. Only the stereo side moves.
//   · ensemble: a decorrelated copy in the side for sections, organs, reeds (lows stay centred).
//   · borrow: a bank with one take per note plays about half its hits from a neighbouring note,
//     so a repeated note is not the same recording every time.
//   · damp: a guitar, bass or plucked string stops at note-off like a hand on the string instead
//     of ringing out the whole sample.
//   · velocity tone: a bank with few velocity layers darkens its soft notes more (`TrackFeel`).
//   · legato: woodwinds, brass and solo strings on a melody slur (`InstrumentExpression`).

public enum InstrumentRealism {
    /// One instrument's realism, before the track decides whether it plays with it.
    public struct Profile: Equatable, Sendable {
        public var keySpread: Float = 0
        public var ensemble: Float = 0
        public var borrow: Float = 0
        public var damp: Float = 0
        public init(keySpread: Float = 0, ensemble: Float = 0, borrow: Float = 0, damp: Float = 0) {
            self.keySpread = keySpread; self.ensemble = ensemble; self.borrow = borrow; self.damp = damp
        }
    }

    /// True when the track plays with the 65 realism: a voice a generator chose or an instrument the
    /// musician put on it from 65 on. Nil in older songs: they sound as before.
    public static func plays(_ track: Track) -> Bool { track.instrumentRealism == true || track.levelMatched == true }

    /// The catalog instrument a track plays (a drum track's kit included), nil for none.
    static func instrument(of track: Track) -> InstrumentEntry? {
        guard let entry = InstrumentCatalog.entry(track.studioSound), entry.fits(track.role) else { return nil }
        return entry
    }

    static let pianos: Set<String> = ["grand-steinway", "grand-kawai", "upright-piano", "upright-yamaha", "piano-v2", "honky-tonk"]
    static let electricKeys: Set<String> = ["rhodes", "fm-piano-tx81z", "clavisynth-tx81z"]
    static let harps: Set<String> = ["concert-harp", "folk-harp"]
    static let strummed: Set<String> = ["banjo", "ukulele", "strumstick"]
    static let sections: Set<String> = ["strings-ensemble", "strings-tremolo", "strings-spiccato", "strings-pizz", "violins", "violas", "cellos"]
    /// Sections that cover the whole range alone: high left, low right, as seen from the hall.
    static let fullRangeSections: Set<String> = ["strings-ensemble", "strings-tremolo", "strings-spiccato", "strings-pizz"]
    static let soloStrings: Set<String> = ["violin-solo", "cello-solo", "upright-arco"]
    static let pizzicato: Set<String> = ["strings-pizz", "violin-solo-pizz"]

    /// The realism of one catalog instrument (all zero for kits and drums: they get the width only).
    public static func profile(of entry: InstrumentEntry) -> Profile {
        let id = entry.id
        if entry.isKit { return Profile() }
        if id.hasPrefix("tex-") { return Profile(ensemble: 0.35) }
        if pianos.contains(id) { return Profile(keySpread: 0.35, ensemble: 0.1, borrow: 2) }
        if id.hasPrefix("harpsichord") { return Profile(keySpread: 0.3, ensemble: 0.1, borrow: 2) }
        if electricKeys.contains(id) { return Profile(keySpread: 0.2, borrow: 2) }
        if id.hasPrefix("organ") { return Profile(keySpread: id == "organ-drawbar" ? 0 : 0.15, ensemble: 0.3) }
        if id == "accordion" || id == "harmonica" { return Profile(ensemble: 0.12) }
        if harps.contains(id) { return Profile(keySpread: 0.35, ensemble: 0.12, borrow: 2) }
        if strummed.contains(id) { return Profile(keySpread: 0.1, ensemble: 0.15, borrow: 3, damp: 0.2) }
        if id == "psaltery" { return Profile(keySpread: 0.25, ensemble: 0.1, borrow: 2) }
        if id == "psaltery-bowed" { return Profile(ensemble: 0.1) }
        if pizzicato.contains(id) { return Profile(keySpread: id == "strings-pizz" ? -0.25 : 0, ensemble: id == "strings-pizz" ? 0.45 : 0.12, borrow: 3) }
        if sections.contains(id) { return Profile(keySpread: fullRangeSections.contains(id) ? -0.25 : 0, ensemble: 0.45) }
        if id == "contrabass" { return Profile(ensemble: 0.3) }
        if soloStrings.contains(id) { return Profile(ensemble: 0.12) }
        if id == "brass-section" { return Profile(keySpread: -0.15, ensemble: 0.35) }
        if id == "trumpet-staccato" { return Profile(ensemble: 0.1, borrow: 2) }
        if id == "timpani" { return Profile(borrow: 2) }
        if id == "dan-tranh" { return Profile(keySpread: 0.3, ensemble: 0.1, borrow: 2) }
        if id == "didgeridoo" { return Profile(ensemble: 0.1) }
        switch entry.family {
        case .guitar:
            if id == "electric-muted" { return Profile(keySpread: 0.12, ensemble: 0.18, borrow: 3, damp: 0.1) }
            return Profile(keySpread: 0.12, ensemble: id == "electric-overdrive" ? 0.25 : 0.18, borrow: 3, damp: 0.25)
        case .bass: return Profile(borrow: 3, damp: 0.12)
        case .mallets: return Profile(keySpread: id == "tubular-bells" || id == "hand-chimes" ? 0.3 : 0.4, ensemble: 0.1, borrow: 2)
        case .world: return Profile(keySpread: 0.25, ensemble: 0.12, borrow: 2)
        case .brass, .woodwinds, .voices: return Profile(ensemble: 0.1)
        case .plucked: return Profile(keySpread: 0.25, ensemble: 0.1, borrow: 2)
        case .strings: return Profile(ensemble: 0.12)
        case .keys: return Profile(keySpread: 0.2, borrow: 2)
        case .synth, .drumKit, .percussion: return Profile()
        }
    }

    /// One track's kernel realism. Width 1 for a stereo pack on any track (the fix); the rest only
    /// when the track plays with realism.
    public static func kernelValue(for track: Track) -> LGTrackRealism {
        var value = LGTrackRealism()
        guard let entry = instrument(of: track) else { return value }
        if entry.full?.stereo == true { value.width = 1 }
        guard plays(track), !entry.isKit else { return value }
        let profile = profile(of: entry)
        value.keySpread = min(1, max(-1, profile.keySpread))
        value.ensemble = min(1, max(0, profile.ensemble))
        value.borrow = min(4, max(0, profile.borrow))
        value.damp = min(2, max(0, profile.damp))
        return value
    }

    /// True when every field is zero: the track sounds as before 65.
    public static func isNeutral(_ value: LGTrackRealism) -> Bool {
        value.width == 0 && value.keySpread == 0 && value.ensemble == 0 && value.borrow == 0 && value.damp == 0
    }

    /// The velocity-tone depth (`LGTrackFeel.velocityTone`) of a track that plays with realism: a
    /// bank with one velocity layer darkens its soft notes most (a velocity-40 note's low-pass sits
    /// about 3.4 octaves above it), two layers less, three or more as before (0.5). Nil = as before.
    static func velocityTone(for track: Track) -> Float? {
        guard plays(track), let entry = instrument(of: track), !entry.isKit else { return nil }
        let layers = entry.core?.layers ?? entry.full?.layers ?? 3
        return layers <= 1 ? 0.85 : layers == 2 ? 0.7 : nil
    }

    /// Woodwinds, brass and solo strings on a melody or a bass part play one note at a time and slur
    /// the notes that touch (`InstrumentExpression`); the articulation pass decides which touch.
    static func slurs(_ track: Track) -> Bool {
        guard plays(track), track.role != .harmony, track.role != .drums, let entry = instrument(of: track) else { return false }
        return sustainedLine(entry)
    }

    /// A wind, brass or bowed solo instrument that phrases a line (breath, bow, slur).
    static func sustainedLine(_ entry: InstrumentEntry) -> Bool {
        switch entry.family {
        case .woodwinds: return true
        case .brass: return entry.id != "brass-section" && entry.id != "trumpet-staccato"
        case .strings: return soloStrings.contains(entry.id)
        default: return false
        }
    }

    /// Instruments whose long notes swell like a breath or a bow (`kernelNoteCurves`).
    static func swells(_ entry: InstrumentEntry) -> Bool {
        switch entry.family {
        case .woodwinds: return true
        case .brass: return entry.id != "trumpet-staccato"
        case .strings: return entry.articulations.contains(.sustain)
        default: return false
        }
    }
}

public extension Project {
    /// 65 · The per-track kernel realism in project track order (at most 8). Empty (count 0,
    /// bit-identical) when every track is neutral: a song without a stereo pack or a realism track.
    func kernelRealism() -> [LGTrackRealism] {
        let values = tracks.prefix(masterBus).map(InstrumentRealism.kernelValue(for:))
        return values.allSatisfy(InstrumentRealism.isNeutral) ? [] : values
    }
}
