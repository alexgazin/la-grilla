import Foundation
import AudioDSP

// MARK: - 61 · Hosted slots from the song (BUILD61_ARCHITECT §A3.2; group A owns this file)
//
// `applyHosted` is called live (AudioController, next to `applyDynamics`) and in exports (OfflineRenderer). It tells
// the kernel the identity of each track index, so a slot attached for a track (`lg_hosted_attach` with
// `HostedKernel.identity(track.id)`) finds its notes on both paths: the live project snapshot names its tracks with
// the same keys (`LGProjectTrack.identity`), and an export (submitted without project tracks) reads this table. A song
// without `Track.instrumentPlugin` sends nothing: no slot is attached, D = 0 and the kernel renders bit-identically.
//
// The app's hosts (group U) own attaching and detaching (GrillaHosted.h has the rules): attach on the control thread
// with the unit's latency and tail in frames; detach, then free the unit only once `lg_hosted_released` answers 1.
// While a slot is attached every other source is `lg_hosted_compensation` frames late (D = 128 + the largest
// latency): an export drops D frames at the start, and live recording subtracts `compensationSeconds`.
public enum HostedKernel {
    /// The key a hosted slot names its track by: the FNV-1a hash of the track's id, the same key the live project
    /// layout gives the kernel (`MIDIController.trackIdentity`), never 0.
    public static func identity(_ id: UUID) -> UInt64 {
        var value: UInt64 = 14_695_981_039_346_656_037
        var bytes = id.uuid
        withUnsafeBytes(of: &bytes) { raw in for byte in raw { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 } }
        return value == 0 ? 1 : value
    }

    /// D in seconds: how much later than the transport every source sounds while a slot is attached (0 without one).
    /// A note played live is heard this much after the tick it was played on, so recording subtracts it.
    public static func compensationSeconds(_ kernel: OpaquePointer, sampleRate: Double) -> Double {
        guard sampleRate > 0 else { return 0 }
        return Double(lg_hosted_compensation(kernel)) / sampleRate
    }
}

public extension Project {
    /// The tracks that play an AUv3 instrument, by index (at most `PluginInstrumentEditing.maximumTracks`).
    var hostedTrackIndices: [Int] { tracks.indices.filter { tracks[$0].instrumentPlugin != nil } }

    /// Sends the kernel the identity of every track (`lg_hosted_tracks`) when the song has plug-in tracks; nothing
    /// otherwise. Returns false only when the kernel refused the table.
    @discardableResult
    func applyHosted(to kernel: OpaquePointer) -> Bool {
        guard !hostedTrackIndices.isEmpty else { return true }
        let identities = tracks.prefix(8).map { HostedKernel.identity($0.id) }
        return identities.withUnsafeBufferPointer { lg_hosted_tracks(kernel, $0.baseAddress, Int32($0.count)) } != 0
    }
}
