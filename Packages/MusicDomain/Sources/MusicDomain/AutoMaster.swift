import Foundation

/// 67 · A generated song comes out at streaming loudness. Rendered as written, Claude's backings
/// measured −28 to −37 LUFS: 15–20 dB under the music people compare them with, which on a phone
/// speaker reads as a thin, toy-like sound. The app's own mastering (`MasteringMeasure`,
/// `MasteringPlanner`, the "Master" screen's two renders and passes) brings the new song to the
/// streaming target; the musician can change or remove it on that screen, and Undo takes it back.
public enum AutoMaster {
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
        let proposal = try MasteringPlanner.propose(Mastering(target: .streaming), source: source, revision: project.revision)
        guard proposal.advice != .silent, proposal.mastering.gainDB >= minimumGainDB else { return nil }
        return proposal.mastering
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
