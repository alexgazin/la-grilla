import Foundation
import AudioDSP

// MARK: - 61 · AUv3 instruments played live (BUILD61_ARCHITECT §A3.1, §A3.4; group U owns this file)
//
// `Track.instrumentPlugin` makes a track play an AUv3 instrument through a hosted slot in the kernel (group A's
// `GrillaHosted.h`); the track keeps its notes, and its built-in sound stays the stand-in where the plug-in is
// missing. `Track.pluginFreeze` keeps the plug-in's rendered sound in the song ("Keep the plugin's sound in the
// song"), stamped with what it was rendered from. Exports render the same graph with offline instances through
// `HostedInstrumentRendering` (the app's `PluginInstrumentOffline`); nil = today's path.
//
// Step 0 holds the fields' validation and limits. Group U adds the stand-in choice by role, the freeze staleness
// stamp, merge and remix behaviour and the host.

/// The audio a frozen plug-in track plays where the plug-in is missing, and what it was rendered from.
public struct FrozenSound: Codable, Equatable, Sendable {
    /// An `AudioAssetRecord` of the song (origin `.plugin`).
    public var assetID: UUID
    /// A stamp of the notes and the plug-in state it was rendered from; a different stamp shows "Update".
    public var stamp: String
    public var renderedAt: Date?
    public init(assetID: UUID, stamp: String, renderedAt: Date? = nil) { self.assetID = assetID; self.stamp = stamp; self.renderedAt = renderedAt }
}

/// What an offline render needs to play plug-in tracks (the app's offline AU instances). Called on the export's
/// task: attach every hosted track to `kernel` (`lg_hosted_attach` with an offline render function) before the first
/// block and detach after the last. Returns the plug-ins that played ("Model D · Moog") for `RenderReceipt.plugins`.
public protocol HostedInstrumentRendering: Sendable {
    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String]
    func detach(kernel: OpaquePointer)
}

public enum PluginInstrumentEditing {
    /// Tracks with a live plug-in (manager decision D5); the interface recommends 2 on A13 iPhones.
    public static let maximumTracks = 4
    public static let recommendedOnA13 = 2

    /// The 61 track fields: an instrument plug-in of kind `.instrument` (≤ 2 MB state), at most 4 of them, and a
    /// frozen sound whose recording is in the song.
    public static func validate(_ project: Project) throws {
        let hosted = project.tracks.filter { $0.instrumentPlugin != nil }
        guard hosted.count <= maximumTracks, hosted.count <= Int(LG_HOSTED_SLOTS) else { throw MusicError.invalidProject }
        for track in hosted {
            guard let plugin = track.instrumentPlugin, plugin.kind == .instrument else { throw MusicError.invalidProject }
            try plugin.validate()
        }
        for track in project.tracks {
            guard let frozen = track.pluginFreeze else { continue }
            guard !frozen.stamp.isEmpty, frozen.stamp.count <= 128, (project.audioAssets ?? []).contains(where: { $0.id == frozen.assetID }),
                  frozen.renderedAt.map({ $0.timeIntervalSinceReferenceDate.isFinite }) ?? true else { throw MusicError.invalidProject }
        }
    }
}
