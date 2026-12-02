import Foundation

/// 60 · Low-latency mode (architect A4, group L): 64 frames on iPhone 13 and newer, 128 as the floor on
/// SE 2 and 11 (manager decision D10), in Jam, Perform and recording, with the render-load monitor
/// (`lg_render_load`) raising the buffer back to 256 frames when blocks run over budget. The actual
/// `ioBufferDuration` is read back after the preference is set, and `lg_low_latency(1)` tells the kernel.
///
/// Step 0: the mode is off, so the preferred I/O buffer stays the 5.3 ms `AudioController` always asked
/// for. `AudioController` reads `preferredBuffer` where it sets the session's preferences.
enum LowLatencyMode {
    /// The I/O buffer duration to ask the audio session for, in seconds.
    static var preferredBuffer: TimeInterval { 0.0053 }
}
