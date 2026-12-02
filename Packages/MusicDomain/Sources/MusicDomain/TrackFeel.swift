import AudioDSP
import Foundation

/// 58 · Thin Swift wrappers over the frozen sound-realism kernel API (step 0). Nothing calls them
/// yet. Group A owns this file and the kernel behind it (A1–A3, A11, glue, LGS2); group B calls
/// `applyFeel` next to `applyDynamics`, group C calls `glue`, group D builds LGS2 banks.
public enum SoundKernel {
    /// Per-track feel in project track order (at most 8). An empty array clears it; all-zero
    /// values are bit-identical to never calling it.
    @discardableResult
    public static func trackFeel(_ kernel: OpaquePointer, _ tracks: [LGTrackFeel]) -> Bool {
        tracks.withUnsafeBufferPointer { buffer in lg_track_feel(kernel, buffer.baseAddress, Int32(buffer.count)) } != 0
    }

    /// The master glue compressor of the studio mix. Off is bit-identical to never calling it.
    @discardableResult
    public static func glue(_ kernel: OpaquePointer, enabled: Bool) -> Bool {
        lg_glue(kernel, enabled ? 1 : 0) != 0
    }

    /// An LGS2 bank (velocity layers × variants), or nil when the zones are invalid or the kernel
    /// cannot build one yet. Release it with `lg_sample_release`.
    public static func sampleBankV2(rate: Int, zones: [LGSampleZone2], pcm: [Int16], ringsOut: Bool) -> OpaquePointer? {
        guard let rate32 = Int32(exactly: rate), let frames = Int32(exactly: pcm.count), let count = Int32(exactly: zones.count) else { return nil }
        return zones.withUnsafeBufferPointer { table in
            pcm.withUnsafeBufferPointer { samples in
                lg_sample_create_v2(rate32, table.baseAddress, count, samples.baseAddress, frames, ringsOut ? 1 : 0)
            }
        }
    }
}

public extension Project {
    /// 58 · Sends the per-track feel (release, velocity curve and tone, per-hit spread, loop seam)
    /// to a live or offline kernel; `seedOrigin` is the first tick of an exported range, so a
    /// fragment hears the same spread as the song. A classic song must leave the kernel classic
    /// (clear it on a reused live kernel). Step 0: sends nothing; group A builds the table from
    /// the instruments and `resolvedFeel(for:)`.
    @discardableResult
    func applyFeel(to kernel: OpaquePointer, seedOrigin: Int = 0) -> Bool {
        true
    }
}
