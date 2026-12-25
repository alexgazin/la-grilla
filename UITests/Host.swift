import XCTest

/// 84 · The tests also run on the server's Intel machines (`intel-ui.yml`), whose simulator needs two to four times as long for every
/// screen. The waits for something to become true are that much longer there; on the ARM machines they stay as written.
enum Host {
    static let pace: Double = ProcessInfo.processInfo.environment["GRILLA_INTEL_HOST"] == "1" ? 3 : 1
}

// The waits of an element and of a waiter under XCTest's own names: inside the test target these come before the library's, so every
// test follows the machine without writing it down. The waits of a test case (`wait(for:timeout:)`, `waitForExpectations(timeout:)`)
// stay XCTest's own and are given `* Host.pace` where they are called (a rule of scripts/audit_presentation.py).
extension XCUIElement {
    func waitForExistence(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return exists
    }

    /// 84: the same for an element that has to leave.
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if !exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return !exists
    }
}

extension XCTWaiter {
    static func wait(for expectations: [XCTestExpectation], timeout seconds: TimeInterval) -> XCTWaiter.Result {
        XCTWaiter().wait(for: expectations, timeout: seconds * Host.pace)
    }
}

extension Host {
    /// 84 · What each accessibility audit looks at. Xcode gives one audit a fixed time, too short on the Intel machines for several
    /// kinds at once ("Audit failed to complete in time"): there every kind gets an audit of its own.
    static func audits(_ kinds: XCUIAccessibilityAuditType...) -> [XCUIAccessibilityAuditType] {
        pace > 1 ? kinds : [kinds.reduce(into: XCUIAccessibilityAuditType()) { $0.formUnion($1) }]
    }
}

extension XCUIApplication {
    /// 85 · An audit that ran out of Xcode's fixed time has said nothing about the screen (code -56). A busy Intel machine gets two more tries;
    /// the third one fails the test like any other error, and so does every issue an audit finds.
    @MainActor func auditInTime(for kinds: XCUIAccessibilityAuditType, _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil) throws {
        var tries = Host.pace > 1 ? 3 : 1
        while true {
            tries -= 1
            do { return try performAccessibilityAudit(for: kinds, issueHandler) } catch {
                let reason = error as NSError
                guard tries > 0, reason.domain == "com.apple.xcode.xctest.accessibilityAudit", reason.code == -56 else { throw error }
                print("The accessibility audit \(kinds.rawValue) ran out of time; \(tries) more")
                // The app goes on with the audit nobody waits for any more, and a second one starts inside the first (stack sample, 25 December).
                RunLoop.current.run(until: Date().addingTimeInterval(40))
            }
        }
    }

    /// 84 · Before `launch()`: on the Intel machines the app logs nothing. Xcode copies the whole system log of the app, several lines for every
    /// element XCTest reads, through a pipe to xcodebuild. When xcodebuild got no processor time there, the pipe was full and the app stood still
    /// in the middle of a line until the query gave up (a menu that opens, the tape that turns). Its own prints and crash reports stay.
    func keepLogQuiet() {
        if Host.pace > 1 { launchEnvironment["OS_ACTIVITY_MODE"] = "disable" }
    }
}

extension XCUIElement {
    /// 85 · Types into an empty field once it has the keyboard, then presses Return. On the Intel machines the letters could come while the keyboard was
    /// still rising, and none of them arrived; there the field is asked for them, and an untouched one gets them again.
    @MainActor func enter(_ words: String, andReturn: Bool = true) {
        let before = value as? String
        if !becomes("hasKeyboardFocus == true", within: 5) { tap(); _ = becomes("hasKeyboardFocus == true", within: 5) }
        typeText(words)
        if Host.pace > 1, !shows(words, not: before, within: 3) {
            // Only some of the letters came: they go first. An untouched field shows its placeholder, and there is nothing to delete.
            let came = value as? String ?? ""
            if came != before { typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: came.count)) } else { tap() }
            typeText(words)
        }
        if andReturn { typeText("\n") }
    }

    @MainActor private func becomes(_ state: String, within seconds: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: state), object: self)], timeout: seconds) == .completed
    }

    @MainActor private func shows(_ words: String, not before: String?, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds * Host.pace)
        repeat {
            if let now = value as? String, now != before, now.contains(words) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }
}
