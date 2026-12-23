import Foundation

/// 84 · Whose sound a track of the next song plays, role by role: the instrument the words name; else a sound the musician picked by hand
/// for the track, or the last song's where the words ask for the same instruments; else the band of the style. Where parts are only added,
/// what the parts that are there play on stays the same way.
///
/// The sound picked by hand used to win only where the style had no band: a hang chosen for the chords gave way to the next song's
/// piano, although nobody had asked for one.
struct KeptSounds {
    private(set) var tracks: [TrackRole: Track] = [:]
    private let adding: Bool

    init(words: String, form: BackingBrief.Form, project: Project) {
        adding = form == .append
        // The words alone: what an answer picks comes after what the musician picked.
        let named = MusicStyleProfile.resolve(words: words).map { $0.instruments(in: words) ?? BackingPlan.Instruments() } ?? InstrumentRequest.plan(words) ?? BackingPlan.Instruments()
        let refused = InstrumentRequest.Refusals(words), sameBand = InstrumentRequest.keepsSounds(words) && project.appMusic != nil
        for role in [TrackRole.harmony, .bass, .melody, .drums] {
            guard named[keyPath: role.slot] == nil, let index = InstrumentTargets.track(for: role, in: project) else { continue }
            let track = project.tracks[index]
            // A locked track keeps everything anyway (`HeldTracks`).
            guard track.locked != true, !(InstrumentCatalog.entry(track.studioSound).map(refused.covers) ?? false) else { continue }
            if role == .drums, HandDrums.wish(words: words, picked: nil, rhythms: []) != nil || RecordedKits.soundWish(in: words) != nil || DrumWish.of(words).handsOnly
                || (InstrumentRequest.refusesSyntheticDrums(words) && track.studioSound == "kit-lofi") { continue }
            let stays = adding ? Self.plays(track, in: project) && (AppMusic.hasSound(track) || role == .harmony || role == .melody)
                : sameBand ? AppMusic.hasSound(track) || Self.plays(track, in: project) : AppMusic.isPicked(track, in: project)
            if stays { tracks[role] = track }
        }
    }

    private static func plays(_ track: Track, in project: Project) -> Bool {
        if track.role == .bass { return StyleBand.hasBass(project) && project.patterns.contains { !$0.chords.isEmpty } }
        return AppMusic.patterns(of: track, in: project).contains(where: AppMusic.plays)
    }

    /// The line-up and the plan with these sounds in the place of the band's.
    func settle(_ plan: BackingPlan, lineup: inout StyleBand.Lineup) -> BackingPlan {
        var plan = plan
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

    /// A melody track kept for its sound plays the new song's lead: a line over the chords where the answer writes none.
    func writeLead(in project: inout Project) {
        guard !adding, let track = tracks[.melody], let index = project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        MelodyWriting.fillSilent(index, in: &project)
    }

    /// The sounds as they were, whatever the steps in between made of them.
    func restore(in project: inout Project) {
        for track in tracks.values {
            guard let index = project.tracks.firstIndex(where: { $0.id == track.id }), project.tracks[index].locked != true else { continue }
            AppMusic.copySound(from: track, to: &project.tracks[index])
        }
    }

    /// The tracks the app chose a sound for, also where it is the one that was there.
    func chosenByApp(_ lineup: StyleBand.Lineup, in project: Project) -> Set<UUID> {
        Set([TrackRole.harmony, .bass, .melody, .drums].compactMap { role in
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
    /// app remembered anything cannot tell.
    static func isPicked(_ track: Track, in project: Project) -> Bool {
        guard let known = project.appMusic else { return false }
        return hasSound(track) && !known.contains(sound(track))
    }

    static func copySound(from old: Track, to track: inout Track) {
        track.studioSound = old.studioSound; track.instrumentRealism = old.instrumentRealism; track.synth = old.synth
        track.instrumentSample = old.instrumentSample; track.padSamples = old.padSamples; track.padEdits = old.padEdits
        track.studioKitOwnPads = old.studioKitOwnPads; track.guideVoice = old.guideVoice
        track.instrumentPlugin = old.instrumentPlugin; track.pluginFreeze = old.pluginFreeze
    }
}
