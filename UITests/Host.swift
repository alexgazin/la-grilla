import XCTest

/// 84 · The tests also run on the server's Intel machines (`intel-ui.yml`), whose simulator needs two to four times as long for every
/// screen. The waits for something to become true are that much longer there; on the ARM machines they stay as written.
enum Host {
    static let pace: Double = ProcessInfo.processInfo.environment["GRILLA_INTEL_HOST"] == "1" ? 3 : 1
}

// The two waits of XCTest under their own names: inside the test target these come before the library's, so every test follows the
// machine without writing it down.
extension XCUIElement {
    @MainActor func waitForExistence(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return exists
    }
}

extension XCTWaiter {
    static func wait(for expectations: [XCTestExpectation], timeout seconds: TimeInterval) -> XCTWaiter.Result {
        XCTWaiter().wait(for: expectations, timeout: seconds * Host.pace)
    }
}
