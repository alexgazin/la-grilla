import Foundation

// MARK: - 68 · A generated song mixed like a record of its genre
//
// Andrey: Claude's songs "sound like a Sega". Measured on the Dilla song with every part on its full
// pack (each track rendered alone, integrated loudness): the Rhodes −29.7 LUFS, the bass line −31.4, the
// vibes −33, the drums −34.4, the strings −47. The drums sat 5 LU under the keys and the strings were
// not heard at all, so the song read as a dull keyboard with a quiet beat; in a record of the genre the
// drums lead and the keys sit under them. The level table (`AudibleArrangement.levels`, `VoiceLevel`)
// was measured on the core banks; the full packs and the drummers' phrases play at other levels. So the
// generated song is measured as it will play: every part alone, through the offline renderer, and each
// fader moves so the parts sit where a mix engineer of the genre puts them against the drums.
public enum AutoMix {
    /// The furthest a fader moves, dB (12 until 84: the heavy guitars' packs need 15 to reach their place in a rock song).
    public static let maximumMoveDB = 15.0
    /// A part this close to its place keeps its fader.
    public static let toleranceDB = 1.0
    /// 84 · How far the whole mix steps back when a part needs more than the +6 dB its fader has. The song's master fader has that
    /// much room above where it starts (−3 dB), so the song does not get quieter (`AutoLevels.masterCeilingDB`).
    public static let maximumStepBackDB = 3.0

    /// Where each part sits against the drums, LU (integrated loudness of the part alone minus that of
    /// the drums alone), by the genre's mixing tradition:
    /// - hip-hop, lo-fi, R&B and the machine styles: drums and bass lead, keys and lead under them;
    /// - pop, funk and disco, house and afro: four-on-the-floor drums, the bass just under them, the lead
    ///   line on top of the chords;
    /// - rock: guitars as loud as the drums, the bass under them;
    /// - jazz, acoustic and world: the band around the chords and the lead, the drums under them.
    public static func targets(for genre: BeatPreset.Genre?) -> [AudibleArrangement.Part: Double] {
        switch genre {
        case .boomBap, .westCoast, .lofi, .rnb, .trap, .drill, .phonk, .bass, .jersey, .reggaeton:
            return [.drums: 0, .bass: -1.5, .chords: -6, .lead: -4, .layer: -10]
        case .rock:
            return [.drums: 0, .bass: -4, .chords: -1, .lead: -2, .layer: -7]
        case .jazz, .acoustic, .world:
            return [.drums: 0, .bass: 0, .chords: 2, .lead: 3, .layer: -4]
        default:
            return [.drums: 0, .bass: -3, .chords: -5, .lead: -2.5, .layer: -9]
        }
    }

    /// Integrated loudness of each audible track with notes, alone (LUFS; silent tracks are left out).
    public static func measure(_ project: Project, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> [UUID: Double] {
        var song = project
        song.mastering = nil
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 24, dither: false)
        let sounding = AutoMaster.sounding(song)
        var result: [UUID: Double] = [:]
        for track in song.tracks where sounding.contains(track.id) {
            try Task.checkCancellation()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("AutoMix-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try await OfflineRenderer.render(song, to: url, settings: settings, isolatedTrack: track.id, samples: samples, takes: takes)
            let report = try MasteringMeasure.analyse(url, gain: 1, bpm: song.bpm, lengthTicks: song.length)
            if !report.isSilent { result[track.id] = report.integratedLUFS }
        }
        return result
    }

    /// The fader moves (track id → new gain, dB) that put the measured parts where `targets` places them.
    /// The drums stay where they are; a song without drums is placed against its chords (or the loudest
    /// part). Locked tracks and tracks already in place keep their faders.
    public static func moves(_ project: Project, loudness: [UUID: Double], genre: BeatPreset.Genre?, locked: Set<UUID> = []) -> [UUID: Double] {
        let table = targets(for: genre)
        // The real guitarist's comping (`GuitarPhrases`) plays the chords where the chord track rests, and so do the heavy guitar's
        // palm-muted chugs (84: they were placed as a layer behind the band, 5 LU under the open chords of the same guitar).
        let guitar = [GuitarPhrases.trackName, DistortedGuitar.palmTrackName]
        let parts = Dictionary(uniqueKeysWithValues: project.tracks.indices.map { index in
            (project.tracks[index].id, project.tracks[index].name.map(guitar.contains) == true ? .chords : AudibleArrangement.part(of: index, in: project))
        })
        // The reference: the first measured drums, else the chords, else the loudest part.
        let reference: (id: UUID, target: Double)? = {
            for part in [AudibleArrangement.Part.drums, .chords] {
                if let track = project.tracks.first(where: { parts[$0.id] == part && loudness[$0.id] != nil }) { return (track.id, table[part] ?? 0) }
            }
            return loudness.max { $0.value < $1.value }.flatMap { id, _ in parts[id].map { (id, table[$0] ?? 0) } }
        }()
        guard let reference, let referenceLUFS = loudness[reference.id] else { return [:] }
        func free(_ track: Track) -> Bool { !locked.contains(track.id) && track.locked != true }
        var result: [UUID: Double] = [:]
        for track in project.tracks where track.id != reference.id && free(track) {
            guard let measured = loudness[track.id], let part = parts[track.id], let target = table[part] else { continue }
            let wanted = referenceLUFS + (target - reference.target)
            let move = max(-maximumMoveDB, min(maximumMoveDB, wanted - measured))
            guard abs(move) >= toleranceDB else { continue }
            result[track.id] = track.gain + move
        }
        // 84 · One guitar on two tracks: its open chords and its chugs come from the same hands and amplifier, so they share a fader.
        if let open = project.tracks.first(where: { $0.name == GuitarPhrases.trackName && loudness[$0.id] != nil }),
           let palm = project.tracks.first(where: { $0.name == DistortedGuitar.palmTrackName && loudness[$0.id] != nil }), free(open), free(palm) {
            result[palm.id] = result[open.id] ?? open.gain
        }
        // 84 · The packs play quietly, and a fader ends at +6 dB: the guitars of a rock song stayed 3 dB under their place. When a part
        // needs more than its fader has, every part steps back by that much.
        let sounding = project.tracks.filter { loudness[$0.id] != nil }
        let over = (result.values.max() ?? 0) - AutoMaster.faderCeilingDB
        if over > 0, sounding.allSatisfy(free) {
            let back = min(maximumStepBackDB, over)
            for track in sounding { result[track.id] = (result[track.id] ?? track.gain) - back }
        }
        return result.mapValues { max(-60, min(AutoMaster.faderCeilingDB, $0)) }
    }

    /// Sets the faders `moves` chose.
    public static func apply(_ moves: [UUID: Double], to project: inout Project) {
        for index in project.tracks.indices {
            if let gain = moves[project.tracks[index].id] { project.tracks[index].gain = gain }
        }
    }

    /// The genre a generated song is mixed as: its parts' beat genre, else the words'.
    public static func genre(of project: Project, words: String = "") -> BeatPreset.Genre? {
        project.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre
            ?? RulesBackingComposer.genre(for: words)
    }

    /// Measures `project` and returns the fader moves for its genre; empty when it needs none or is not
    /// one the automatic pass touches (`AutoMaster.wants`).
    public static func balance(_ project: Project, words: String = "", samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> [UUID: Double] {
        guard AutoMaster.wants(project) else { return [:] }
        let loudness = try await measure(project, samples: samples, takes: takes)
        return moves(project, loudness: loudness, genre: genre(of: project, words: words))
    }
}
