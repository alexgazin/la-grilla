import Foundation

// MARK: - 60 · Latency lab (architect A4; group L)
//
// The kernel plays a known chirp and stamps its host time, the input ring stamps capture time and a
// C++ GCC-PHAT finds the lag (`GrillaLatency.h`); the result goes into the existing per-route
// calibration (`Session.routeLatency`). Touch → sound uses the acoustic tap method plus `lg_pad_at`
// stamps. A 64/128-frame mode has a render-load monitor and an automatic fallback. Step 0: the
// acceptance rules' constants and the switch the pad surface reads.

public enum LatencyLab {
    /// Probes played per measurement, found probes needed, the confidence a probe needs and the
    /// largest spread accepted (architect A4.1).
    public static let probes = 8
    public static let probesNeeded = 6
    public static let minimumConfidence = 0.5
    public static let maximumSpreadMilliseconds = 2.0

    /// While true, pads call `lg_pad_at` with the touch's host time so the kernel stamps when the hit
    /// sounds (`lg_touch_stamps`, the software touch → engine measure). Off by default; the lab turns
    /// it on for its touch test. Scheduling is the same either way.
    public static var stampTouches: Bool {
        get { switchboard.stampTouches }
        set { switchboard.stampTouches = newValue }
    }

    private static let switchboard = Switchboard()

    private final class Switchboard: @unchecked Sendable {
        private let lock = NSLock()
        private var stamping = false
        var stampTouches: Bool {
            get { lock.lock(); defer { lock.unlock() }; return stamping }
            set { lock.lock(); stamping = newValue; lock.unlock() }
        }
    }
}
