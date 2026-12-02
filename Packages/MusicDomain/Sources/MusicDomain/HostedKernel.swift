import Foundation
import AudioDSP

// MARK: - 61 · Hosted slots from the song (BUILD61_ARCHITECT §A3.2; group A owns this file)
//
// `applyHosted` is called live (AudioController, next to `applyDynamics`) and in exports (OfflineRenderer). It tells
// the kernel which tracks play through hosted slots; the app's host attaches the unit's render function per slot
// (`lg_hosted_attach`). A song without `Track.instrumentPlugin` sends nothing: no slot is attached, D = 0 and the
// kernel renders bit-identically.
//
// Step 0: the call site exists and does nothing. Group A fills it (identities, latencies, detaches).
public extension Project {
    /// The tracks that play an AUv3 instrument, by index (at most `PluginInstrumentEditing.maximumTracks`).
    var hostedTrackIndices: [Int] { tracks.indices.filter { tracks[$0].instrumentPlugin != nil } }

    @discardableResult
    func applyHosted(to kernel: OpaquePointer) -> Bool {
        guard !hostedTrackIndices.isEmpty else { return true }
        return lg_hosted_compensation(kernel) >= 0
    }
}
