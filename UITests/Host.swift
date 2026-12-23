import Foundation

/// 84 · The tests also run on the server's Intel machines (`intel-ui.yml`), whose simulator needs two to four times as long for every
/// screen. The waits for something to become true are that much longer there; on the ARM machines they stay as written.
enum Host {
    static let pace: Double = ProcessInfo.processInfo.environment["GRILLA_INTEL_HOST"] == "1" ? 3 : 1
}
