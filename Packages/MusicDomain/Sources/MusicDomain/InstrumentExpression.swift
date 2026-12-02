import AudioDSP
import Foundation

// MARK: - 59 · Per-track expression for the kernel (architect A6)
//
// Live playback (`AudioController.submit`, `mix`) and every export (`OfflineRenderer`) call
// `applyExpression` next to `applyFeel`, so both hear the same vibrato, legato, release samples
// and choke fades. The values come from the catalog (`InstrumentEntry.expression`); Claude and the
// UI never set DSP numbers. Group C owns this file.

public extension Project {
    /// The per-track kernel expression in project track order (at most 8). Step 0: empty, which is
    /// the classic behaviour (count 0 is bit-identical). Group C fills it from the catalog for tracks
    /// with a catalog `studioSound`; a classic song keeps sending count 0.
    func kernelExpression() -> [LGTrackExpression] { [] }

    /// Sends the per-track expression to a live or offline kernel. Returns false if the kernel
    /// refused it.
    @discardableResult func applyExpression(to kernel: OpaquePointer) -> Bool {
        let tracks = kernelExpression()
        return tracks.withUnsafeBufferPointer { lg_track_expression(kernel, $0.baseAddress, Int32($0.count)) } != 0
    }
}
