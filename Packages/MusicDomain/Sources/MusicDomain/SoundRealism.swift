import Foundation

// MARK: - 58 · Sound realism: the data contract (step 0)
//
// Every new field is optional and nil means classic: a song saved before build 58 compiles the
// same notes, renders the same WAV and saves without new keys. The schema version stays 15.
// Claude only ever picks the raw values below; DSP tables live in code (PlaybackFeel, TrackFeel,
// StudioMix).

/// How freely a part is played. The feel moves timing and velocity in playback and export only
/// (`AudioController.submit`, `OfflineRenderer.render`); the Grid, piano roll, analysis and MIDI
/// export stay on the grid. Note decisions that come with it (strum, guitar shapes, voice leading,
/// bass articulation) go through `BackingRender`.
///
/// A part plays `section.backing?.feel ?? project.feel ?? .none` (`Project.resolvedFeel(for:)`).
/// Careful with `.none` on an optional: `feel == .none` on a `FeelLevel?` compares with nil; write
/// `feel == FeelLevel.none` or resolve the optional first.
public enum FeelLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, light, natural, loose
    public var id: String { rawValue }
    /// English name: "On the grid", "Light", "Natural", "Loose".
    public var title: String {
        switch self {
        case .none: "On the grid"
        case .light: "Light"
        case .natural: "Natural"
        case .loose: "Loose"
        }
    }
    /// The key the app localizes. "Light" and "Natural" already name other things in the catalog
    /// (the light appearance, the natural bass register), so those two have their own keys.
    public var titleKey: String {
        switch self {
        case .none: "On the grid"
        case .light: "feel.light"
        case .natural: "feel.natural"
        case .loose: "Loose"
        }
    }
    /// VoiceOver value (English; the app localizes it).
    public var spokenSummary: String {
        switch self {
        case .none: "Exactly on the grid, as before"
        case .light: "Slight timing and velocity drift"
        case .natural: "Snare a touch behind, chords roll"
        case .loose: "Wider drift, lazy strum"
        }
    }
}

/// How fast the strumming hand crosses the strings (the strum texture only; nil = normal).
public enum StrumHand: String, Codable, CaseIterable, Identifiable, Sendable {
    case tight, normal, lazy
    public var id: String { rawValue }
    /// English name: "Tight", "Normal", "Lazy".
    public var title: String {
        switch self {
        case .tight: "Tight"
        case .normal: "Normal"
        case .lazy: "Lazy"
        }
    }
    /// The key the app localizes ("Normal" is already a feminine «Обычная» in the catalog).
    public var titleKey: String { self == .normal ? "strum-hand.normal" : title }
}

/// The shared room of the studio mix.
public enum StudioRoom: String, Codable, CaseIterable, Identifiable, Sendable {
    case dry, little, spacious
    public var id: String { rawValue }
    /// English name, also the key the app localizes: "Dry", "A little", "Spacious".
    public var title: String {
        switch self {
        case .dry: "Dry"
        case .little: "A little"
        case .spacious: "Spacious"
        }
    }
}

/// 58 · "Studio mix": one room for every track, gentle glue on the master and the limiter.
/// `Project.studioMix == nil` is off (every song before 58). The sheet's rows map to:
/// on = non-nil, Room = `room`, Glue = `glue`, Limiter = the existing `masterFX.limiter` flag
/// (turning the studio on sets it in the same edit; turning it off leaves it).
/// Track levels, pans and their own sends stay as they are.
public struct StudioMix: Codable, Equatable, Hashable, Sendable {
    public var room: StudioRoom
    /// Master glue compressor (2:1, 20 ms / 250 ms, about −2 dB): `lg_glue`.
    public var glue: Bool
    public init(room: StudioRoom = .little, glue: Bool = true) { self.room = room; self.glue = glue }
}

/// 58 · Settings › "Sound for new songs". App-wide preferences, never stored in a project: they
/// decide only what a new song starts with. Older songs keep their sound.
public struct SoundDefaults: Codable, Equatable, Sendable {
    /// UserDefaults keys.
    public enum Key {
        public static let studioMix = "sound.new-songs.studio-mix"
        public static let feel = "sound.new-songs.feel"
        public static let touchStrength = "sound.new-songs.touch-strength"
        /// 59: "Recorded instruments by genre".
        public static let instruments = "sound.new-songs.instruments"
    }
    /// New songs start with the studio mix on.
    public var studioMix: Bool
    /// The feel of a new song whose genre has no preset (`.none` = on the grid).
    public var feel: FeelLevel
    /// The handpan map plays louder near the centre of a field (off = velocity 100, as in 57).
    public var touchStrength: Bool
    /// 59: new songs take recorded instruments and kits by genre (`InstrumentCatalog.defaults(for:)`;
    /// group C wires it into `apply`). Off under UI tests unless `--sound-defaults=59`
    /// (`Build59Launch.genreInstruments`).
    public var instruments: Bool

    public init(studioMix: Bool = true, feel: FeelLevel = .natural, touchStrength: Bool = true, instruments: Bool = true) {
        self.studioMix = studioMix; self.feel = feel; self.touchStrength = touchStrength; self.instruments = instruments
    }

    public static func load(from defaults: UserDefaults = .standard) -> SoundDefaults {
        let fallback = SoundDefaults()
        return SoundDefaults(studioMix: defaults.object(forKey: Key.studioMix) as? Bool ?? fallback.studioMix,
                             feel: defaults.string(forKey: Key.feel).flatMap(FeelLevel.init(rawValue:)) ?? fallback.feel,
                             touchStrength: defaults.object(forKey: Key.touchStrength) as? Bool ?? fallback.touchStrength,
                             instruments: defaults.object(forKey: Key.instruments) as? Bool ?? fallback.instruments)
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(studioMix, forKey: Key.studioMix)
        defaults.set(feel.rawValue, forKey: Key.feel)
        defaults.set(touchStrength, forKey: Key.touchStrength)
        defaults.set(instruments, forKey: Key.instruments)
    }

    /// The song-level feel of a new song: the genre's preset when the genre is known, else
    /// `feel`. Nil stands for on the grid (a song never stores `.none`). "On the grid" in
    /// Settings opts out: no genre preset brings a feel back then.
    public func feel(for genre: BeatPreset.Genre?) -> FeelLevel? {
        guard feel != FeelLevel.none else { return nil }
        let level = genre.map(Self.feel(of:)) ?? feel
        return level == FeelLevel.none ? nil : level
    }

    /// The designer's feel per genre (every genre has one): techno and chiptune stay on the
    /// grid, club and trap styles play light, band styles natural, and lo-fi, jazz, acoustic
    /// and world loose. `RulesBackingComposer.feel(for:)` (offline Claude) reads the same table.
    /// One genre table for the whole app: the backing composer's (techno and chiptune stay on the grid).
    public static func feel(of genre: BeatPreset.Genre) -> FeelLevel { RulesBackingComposer.feel(for: genre) }

    /// The studio mix of a new song (room by genre, glue on), or nil when the setting is off.
    public func studioMix(for genre: BeatPreset.Genre?) -> StudioMix? {
        studioMix ? StudioMix.preset(for: genre) : nil
    }

    /// Fills in a freshly made song (`Session.create`, "a track in a minute"). Remixes and lessons
    /// keep the values of their source song and do not call this. Group C wires it; group D adds
    /// the studio sounds (`Track.studioSound`) it picks.
    public func apply(to project: inout Project, genre: BeatPreset.Genre?) {
        project.feel = feel(for: genre)
        project.setStudioMix(studioMix(for: genre))
        // 59: with "Recorded instruments by genre" on, the genre's recorded chords, bass, lead and
        // kit (offline rules, `InstrumentCatalog.defaults(for:)`). Off under UI tests unless
        // `--sound-defaults=59` (the caller clears `instruments`). 65: an upright bass gets its phone lift.
        if instruments, let genre { applyGenreInstruments(genre, to: &project); AudibleArrangement.present(&project) }
        // 64: a song that starts with a beat but no genre (the starter template) plays the studio kit.
        else if instruments { applyStandardKit(to: &project) }
        // With the studio setting on: the studio piano (or steel guitar for a strummed song) on
        // the chord track, when the kernel can play layered recordings; v1 stays the fallback.
        if studioMix { applyStudioSounds(to: &project) }
    }

    /// 59 · The genre's recorded instruments on a new song's tracks that have no sound of their
    /// own (no sample, synth or studio sound): the chord track, the bass, the first melody and the
    /// drum track's kit. An id the catalog lacks keeps today's sound. Only new songs call this, so
    /// older songs never change.
    func applyGenreInstruments(_ genre: BeatPreset.Genre, to project: inout Project) {
        guard StudioSoundPCM.kernelSupportsLGS2 else { return }
        let picks = InstrumentCatalog.defaults(for: genre)
        func free(_ track: Track) -> Bool {
            // 65: a stand-in synth (`AudibleArrangement`) is no sound of its own; `setInstrument` clears it.
            track.instrumentSample == nil && (track.synth == nil || AudibleArrangement.isStandIn(track.synth)) && track.studioSound == nil && track.locked != true
        }
        if let id = picks.chords, let index = project.tracks.firstIndex(where: { $0.role == .harmony && free($0) }) {
            try? project.setInstrument(id, track: index)
        }
        if let id = picks.bass, let index = project.tracks.firstIndex(where: { $0.role == .bass && free($0) }) {
            try? project.setInstrument(id, track: index)
        }
        let lead = project.tracks.firstIndex { track in
            track.role == .melody && free(track) && track.name != BeatMachine.bassTrackName && !SongEditParser.isBassName(track.name)
        }
        if let id = picks.lead, let index = lead { try? project.setInstrument(id, track: index) }
        if let id = picks.kit, let drums = project.tracks.first(where: { $0.role == .drums }), drums.studioSound == nil,
           (drums.padEdits ?? [:]).isEmpty, (try? project.setKit(id)) != nil {
            // 64: the song's beats play on the pads the kit has.
            RecordedKits.fit(&project)
        }
    }

    /// 64 · The studio acoustic kit (`RecordedKits.standard`) for a new song with drums and no genre,
    /// when its drum track has no sound of its own.
    func applyStandardKit(to project: inout Project) {
        guard StudioSoundPCM.kernelSupportsLGS2, RecordedKits.hasDrums(project) else { return }
        RecordedKits.apply(RecordedKits.standard, to: &project)
    }
}

public extension Project {
    /// 58 · The feel a part plays with: its own, else the song's, else on the grid.
    func resolvedFeel(for section: Section) -> FeelLevel {
        section.backing?.feel ?? feel ?? FeelLevel.none
    }

    /// True when any part plays with a feel other than on the grid.
    var playsWithFeel: Bool {
        sections.contains { resolvedFeel(for: $0) != FeelLevel.none }
    }

    /// True when nothing of build 58 is set: such a song must sound exactly as in build 57.
    var isClassicSound: Bool {
        feel == nil && studioMix == nil && tracks.allSatisfy { $0.studioSound == nil }
            && sections.allSatisfy { $0.backing?.feel == nil && $0.backing?.strumHand == nil }
    }
}

/// 58 · Ids of recorded studio sounds (`Track.studioSound`, e.g. "piano-v2", "steel-guitar").
/// An id this build does not know is still valid: the track plays its `instrumentSample` (v1).
public enum StudioSoundID {
    public static func isValid(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 46 || byte == 95
        }
    }
}
