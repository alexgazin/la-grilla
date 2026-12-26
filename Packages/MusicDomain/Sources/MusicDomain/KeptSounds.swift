import Foundation

/// 84 · Whose sound a track of the next song plays, role by role: the instrument the words name; else a sound the musician picked by hand
/// for the track, or the last song's where the words ask for the same instruments; else the band of the style. Where parts are only added,
/// what the parts that are there play on stays the same way.
///
/// The sound picked by hand used to win only where the style had no band: a hang chosen for the chords gave way to the next song's
/// piano, although nobody had asked for one.
struct KeptSounds {
    /// The tracks that keep their sound.
    private(set) var tracks: [TrackRole: Track] = [:]
    /// The tracks whose sound gives way to what the words ask for.
    private(set) var leaving: Set<UUID> = []
    /// Those of them whose instrument the words leave out, or the musician plays over the song.
    private(set) var refused: Set<UUID> = []
    private let form: BackingBrief.Form, leads: Bool
    /// A kit the words ask for that no name of an instrument stands for ("only percussion, no drum kit").
    private let kit: String?
    /// The lead of added parts: a trumpet or a violin named for them alone leads over the song's chords, as it does over a band.
    private let lead: String?

    /// `lineup`: who plays in the new song; what the words name has its place in it already. `leads`: a lead may be written.
    init(words: String, lineup: StyleBand.Lineup, form: BackingBrief.Form, leads: Bool, project: Project) {
        self.form = form; self.leads = leads
        if case .kit(let id)? = RecordedKits.soundWish(in: words), !lineup.refusesDrums { kit = id } else { kit = nil }
        var picks = lineup.instruments
        if form == .append, leads, !lineup.only, picks.melody == nil, let line = picks.chords, MissingSounds.leads(line) {
            lead = line; picks.melody = line; picks.chords = nil
        } else { lead = nil }
        // The words alone: what an answer picks comes after what the musician picked.
        let kins = InstrumentRequest.wantedKin(words).values, named = kins.reduce(into: Set<String>()) { $0.formUnion($1) }, synths = InstrumentRequest.synthsWanted(words)
        let refusals = InstrumentRequest.Refusals(words), own = OwnInstrument.kin(in: words)
        let sameBand = InstrumentRequest.keepsSounds(words) && project.appMusic != nil
        // Nobody but the musician leads, or the words name everybody who plays.
        let noLead = lineup.only || OwnInstrument.leads(words) || RhythmOnly(words).muted.contains(.melody)
        func isAskedAnew(_ track: Track, _ role: TrackRole) -> Bool {
            if let pick = picks[keyPath: role.slot], case let id = InstrumentCatalog.repair(pick, role: role)?.entry.id ?? pick, named.contains(id) {
                // "Soul with keys", "a guitar song": the keyboard or the guitar the track plays is the one the words name.
                return track.studioSound.map { sound in role != .drums && kins.contains { $0.contains(id) && $0.contains(sound) } } != true
            }
            guard role == .drums else { return synths.contains(.part(role)) }
            return HandDrums.wish(words: words, picked: nil, rhythms: []) != nil || RecordedKits.soundWish(in: words) != nil || DrumWish.of(words).handsOnly
        }
        func isRefused(_ track: Track, _ role: TrackRole) -> Bool {
            if role == .drums { return InstrumentRequest.refusesSyntheticDrums(words) && Self.isMachine(track) }
            if let entry = InstrumentCatalog.entry(track.studioSound) { return refusals.covers(entry) || own.contains(entry.id) || (role == .melody && refusals.solos.contains(entry.id)) }
            return track.synth.map { patch in refusals.covers(synth: SynthPatch.presets.first { $0.patch == patch }?.name ?? "", role: role) } ?? false
        }
        for role in [TrackRole.harmony, .bass, .melody, .drums] {
            // A locked track keeps everything anyway (`HeldTracks`).
            guard let index = InstrumentTargets.track(for: role, in: project), project.tracks[index].locked != true else { continue }
            let track = project.tracks[index]
            let stays = switch form {
            // The built-in voice is a sound like any other: the parts that are there were heard with it.
            case .append: Self.plays(track, in: project)
            default: sameBand ? AppMusic.hasSound(track) || Self.plays(track, in: project) : AppMusic.isPicked(track, in: project)
            }
            guard stays else { continue }
            if isRefused(track, role) { refused.insert(track.id) }
            if refused.contains(track.id) || isAskedAnew(track, role) { leaving.insert(track.id) } else if role != .melody || form == .append || !noLead { tracks[role] = track }
        }
    }

    /// The song without the picked sounds that give way: the new one is written as over a song nobody touched. A trumpet the words name took the
    /// place of a violin on its emptied track, where nobody wrote it a note, and a picked drum kit stayed under "no drum kit".
    @discardableResult
    func leave(_ project: inout Project) -> Bool {
        guard form == .free, !leaving.isEmpty else { return false }
        for id in leaving {
            guard let index = project.tracks.firstIndex(where: { $0.id == id }) else { continue }
            // The chords and the drums are the two tracks every song has.
            guard [TrackRole.harmony, .drums].contains(project.tracks[index].role) else { try? project.deleteTrack(id); continue }
            project.tracks[index] = AppMusic.unplayed(project.tracks[index], in: project)
            if let known = project.appMusic { project.appMusic = Set(known).union([AppMusic.sound(project.tracks[index])]).sorted() }
        }
        return true
    }

    /// A drum machine's sound: the sampled lo-fi kit or the pads the app draws, not a kit of the musician's own samples.
    private static func isMachine(_ track: Track) -> Bool {
        guard track.studioSound == nil else { return track.studioSound == "kit-lofi" }
        let pads = (track.padSamples ?? [:]).values
        return !pads.isEmpty && pads.allSatisfy { PaletteEngine.isFactoryKitSound($0.name) }
    }

    private static func plays(_ track: Track, in project: Project) -> Bool {
        if track.role == .bass { return StyleBand.hasBass(project) && project.patterns.contains { !$0.chords.isEmpty } }
        return AppMusic.patterns(of: track, in: project).contains(where: AppMusic.plays)
    }

    /// The line-up and the plan with these sounds in the place of the band's.
    func settle(_ plan: BackingPlan, lineup: inout StyleBand.Lineup) -> BackingPlan {
        var plan = plan
        if let lead { lineup.instruments.chords = nil; lineup.instruments.melody = lead }
        // In a song that keeps its parts a placed beat leaves the track the kit it has.
        if form == .keep, tracks[.drums] == nil, lineup.instruments.drums == nil { lineup.instruments.drums = kit }
        for (role, track) in tracks {
            let sound = InstrumentCatalog.entry(track.studioSound)?.id
            lineup.synths[role] = nil
            lineup.instruments[keyPath: role.slot] = sound
            // The beats are written for the kit that plays them.
            guard role == .drums, let sound else { continue }
            var picks = plan.instruments ?? BackingPlan.Instruments()
            picks.drums = sound
            plan.instruments = picks
        }
        return plan
    }

    /// The new song's lead plays on a melody track that is there and empty (kept for its sound, or given one now): a line over the chords where
    /// the answer writes none. In a song that keeps its parts an empty track is the musician's to fill.
    func writeLead(_ lineup: StyleBand.Lineup, in project: inout Project) {
        guard leads, form == .free, tracks[.melody] != nil || lineup.instruments.melody != nil || lineup.synths[.melody] != nil,
              let index = InstrumentTargets.track(for: .melody, in: project) else { return }
        MelodyWriting.fillSilent(index, in: &project)
    }

    /// The sounds as they were, whatever the steps in between made of them.
    func restore(in project: inout Project) {
        for track in tracks.values {
            guard let index = project.tracks.firstIndex(where: { $0.id == track.id }), project.tracks[index].locked != true else { continue }
            AppMusic.copySound(from: track, to: &project.tracks[index])
        }
    }

    /// The tracks the app chose a sound for, also where it is the one that was there. Where parts are added, those of the musician's parts stay whose
    /// they were.
    func chosenByApp(_ lineup: StyleBand.Lineup, in project: Project) -> Set<UUID> {
        guard form != .append else { return [] }
        return Set([TrackRole.harmony, .bass, .melody, .drums].compactMap { role in
            guard tracks[role] == nil, lineup.instruments[keyPath: role.slot] != nil || lineup.synths[role] != nil,
                  let index = InstrumentTargets.track(for: role, in: project), project.tracks[index].locked != true else { return nil }
            return project.tracks[index].id
        })
    }
}

extension TrackRole {
    /// The place of this role in a plan's instruments.
    var slot: WritableKeyPath<BackingPlan.Instruments, String?> {
        switch self { case .harmony: \.chords; case .bass: \.bass; case .melody: \.melody; case .drums: \.drums }
    }
}

extension AppMusic {
    /// Whether the track plays a sound of its own, not the one every new track starts with.
    static func hasSound(_ track: Track) -> Bool {
        track.studioSound != nil || track.synth != nil || track.instrumentSample != nil || track.instrumentPlugin != nil || track.guideVoice != nil
            || !(track.padSamples ?? [:]).isEmpty || !(track.padEdits ?? [:]).isEmpty
    }

    /// Whether the musician picked the sound of the track: it has one, and the app remembers no such choice of its own. A song from before the
    /// app remembered anything cannot tell, also not of the sounds it still has after the app wrote on in it (`unsure`).
    static func isPicked(_ track: Track, in project: Project) -> Bool {
        guard let known = project.appMusic else { return false }
        return hasSound(track) && !known.contains(sound(track)) && !known.contains(unsure(track))
    }

    static func copySound(from old: Track, to track: inout Track) {
        track.studioSound = old.studioSound; track.instrumentRealism = old.instrumentRealism; track.synth = old.synth
        track.instrumentSample = old.instrumentSample; track.padSamples = old.padSamples; track.padEdits = old.padEdits
        track.studioKitOwnPads = old.studioKitOwnPads; track.guideVoice = old.guideVoice
        track.instrumentPlugin = old.instrumentPlugin; track.pluginFreeze = old.pluginFreeze
    }
}
