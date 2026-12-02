import Foundation

// MARK: - 61 · Karaoke and practice overrides (BUILD61_ARCHITECT §A1.8; group P owns this file)
//
// Karaoke's "Vocals: Off · Quiet · As is" and practice's "I'm playing: Off · Quiet" are runtime gains: the session
// applies the overlay to a copy of the song in `sync()` (beside the drum-take playback) before `audio.submit`. Never
// in the project, its history, Undo or an export. Speed and transpose are the render front's (`GrillaFront.h`).
//
// Step 0 holds the overlay and its application; group P adds loop snapping, the loop chips and the A/B rules.
public struct PracticeOverlay: Equatable, Sendable {
    /// "Quiet": 15 dB down, so a guide is still heard (design §1.8, §1.9).
    public static let quietDB = -15.0

    /// Audio tracks (stems) and MIDI tracks to change: nil = muted, a number = dB added to the track's gain.
    public var audioTracks: [UUID: Double?] = [:]
    public var tracks: [UUID: Double?] = [:]
    public init(audioTracks: [UUID: Double?] = [:], tracks: [UUID: Double?] = [:]) { self.audioTracks = audioTracks; self.tracks = tracks }

    public var isEmpty: Bool { audioTracks.isEmpty && tracks.isEmpty }

    /// The song as it plays during practice (runtime only).
    public func applied(to project: Project) -> Project {
        guard !isEmpty else { return project }
        var copy = project
        for index in copy.tracks.indices {
            guard let change = tracks[copy.tracks[index].id] else { continue }
            if let decibels = change { copy.tracks[index].gain = max(-61, min(6, copy.tracks[index].gain + decibels)) } else { copy.tracks[index].mute = true }
        }
        for index in (copy.audioTracks ?? []).indices {
            guard let change = audioTracks[copy.audioTracks![index].id] else { continue }
            if let decibels = change { copy.audioTracks![index].gain = max(-61, min(6, copy.audioTracks![index].gain + decibels)) } else { copy.audioTracks![index].mute = true }
        }
        return copy
    }
}
