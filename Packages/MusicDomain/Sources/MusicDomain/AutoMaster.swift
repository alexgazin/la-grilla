import Foundation

/// 67 · A generated song comes out at a phone-friendly loudness (77: −11 LUFS; 67 aimed at streaming's −14). Rendered as written, Claude's backings
/// measured −28 to −37 LUFS: 15–20 dB under the music people compare them with, which on a phone
/// speaker reads as a thin, toy-like sound. The app's own mastering (`MasteringMeasure`,
/// `MasteringPlanner`, the "Master" screen's two renders and passes) brings the new song to the
/// streaming target; the musician can change or remove it on that screen, and Undo takes it back.
public enum AutoMaster {
    /// 77 · The loudness a new song is mastered to. Streaming's −14 LUFS is the level services turn music down to;
    /// on a phone speaker it still sat well under a voice or a video, so the player had to raise the volume and
    /// was hit by the next app. −11 LUFS is the level of a loud-but-not-squeezed phone mix; the mastering stage
    /// still stops at 6 dB of ceiling squeeze (`Mastering.squeezeLimitDB`) and the true-peak ceiling stays at −1 dBTP.
    public static let targetLUFS = -11.0
    /// 77 · How far the ceiling may squeeze the peaks of a new song, dB (the Master screen keeps 6 dB). Measured on
    /// generated songs: 6 dB leaves them at −13.5…−15.8 LUFS, 9 dB at −12…−13.3, and past 10 dB the drums distort.
    public static let squeezeLimitDB = 9.0

    /// 77 · Where a new song's mix sits before mastering, LUFS. The sample packs render quietly (the parts of a
    /// generated song measured −30 to −34 LUFS alone and the whole song about −32), more than the mastering's +18 dB
    /// can bring up, so the faders come up first (`lift`) and the mastering does the rest.
    public static let preMasterLUFS = -20.0
    /// The loudest a fader goes.
    static let faderCeilingDB = 6.0

    /// The gain below which the song is already loud enough and keeps no mastering.
    public static let minimumGainDB = 1.0

    /// Whether a song is one this pass masters: nothing mastered yet and no recorded audio of the
    /// musician's (a sung or played take keeps the mix the musician made).
    public static func wants(_ project: Project) -> Bool {
        project.mastering == nil && !project.hasAudioTracks && project.tracks.contains { !$0.clips.isEmpty }
    }

    /// The streaming master for `project`, measured on its own renders; nil when it is silent,
    /// already loud, mastered, or holds recorded audio.
    public static func mastering(for project: Project, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> Mastering? {
        guard wants(project) else { return nil }
        let source = try await MasteringMeasure.measure(project, samples: samples, takes: takes)
        defer { source.discard() }
        try Task.checkCancellation()
        let proposal = try MasteringPlanner.propose(Mastering(target: .custom, customLUFS: targetLUFS, glue: .medium), source: source,
                                                     revision: project.revision, squeezeLimitDB: squeezeLimitDB)
        guard proposal.advice != .silent, proposal.mastering.gainDB >= minimumGainDB else { return nil }
        return proposal.mastering
    }

    /// What the automatic pass decided for a song: how far the faders come up, and the master on top of that.
    public struct Plan: Sendable {
        public var liftDB: Double
        public var mastering: Mastering?
    }

    /// The faders' lift and the mastering for `project`, the master measured on the song with the lift applied;
    /// nil when the song is not one this pass masters. Apply with `applyLift` then `apply(_:measured:to:)` on the
    /// lifted song.
    public static func plan(for project: Project, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> Plan? {
        guard wants(project) else { return nil }
        let lifted = try await lift(for: project, samples: samples, takes: takes)
        var song = project
        applyLift(lifted, to: &song)
        let mastering = try await mastering(for: song, samples: samples, takes: takes)
        return Plan(liftDB: lifted, mastering: mastering)
    }

    /// How far to raise the faders (all by the same amount, dB) so the song's mix sits at `preMasterLUFS`: measured on
    /// the song as it is, limited by the loudest fader (no fader passes +6 dB) and never negative.
    public static func lift(for project: Project, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> Double {
        guard wants(project) else { return 0 }
        let source = try await MasteringMeasure.measure(project, samples: samples, takes: takes)
        defer { source.discard() }
        try Task.checkCancellation()
        return lift(forLUFS: source.before.integratedLUFS, in: project)
    }

    /// The lift for a measured mix: up to the pre-master level, within the faders' headroom.
    static func lift(forLUFS measured: Double, in project: Project) -> Double {
        guard measured.isFinite, measured > -120 else { return 0 }
        let tracks = project.tracks.filter { !$0.mute && !$0.clips.isEmpty && $0.locked != true }
        guard let loudest = tracks.map(\.gain).max() else { return 0 }
        let headroom = max(0, faderCeilingDB - loudest)
        let wanted = max(0, preMasterLUFS - measured)
        let lift = min(wanted, headroom)
        return lift >= 0.5 ? (lift * 10).rounded() / 10 : 0
    }

    /// Raises the faders of the song's own tracks by `db` (none past +6 dB).
    public static func applyLift(_ db: Double, to project: inout Project) {
        guard db > 0 else { return }
        for index in project.tracks.indices where !project.tracks[index].mute && !project.tracks[index].clips.isEmpty && project.tracks[index].locked != true {
            project.tracks[index].gain = min(faderCeilingDB, project.tracks[index].gain + db)
        }
    }

    /// Puts `mastering` on the song when its music is still the one that was measured (a save may
    /// have moved the revision on; an edit of the tracks, parts or patterns keeps the song as it is).
    public static func apply(_ mastering: Mastering, measured song: Project, to project: inout Project) -> Bool {
        guard wants(project), project.tracks == song.tracks, project.sections == song.sections, project.patterns == song.patterns,
              project.bpm == song.bpm, project.master == song.master else { return false }
        var value = mastering
        value.measured?.revision = project.revision + 1
        project.mastering = value
        project.normalizeSchema()
        return true
    }
}
