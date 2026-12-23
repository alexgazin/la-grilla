import XCTest

/// 59 · Test access: the test IPA's built-in code, or a tester's link (`lagrilla://claude?code=…`,
/// opened from the server's /join page), turns Claude on through the La Grilla server, so musicians
/// never type a key. No request is sent here; the tests check what Settings show.
final class ClaudeTestAccessUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    override func tearDown() {
        // Leave Claude unconfigured for the tests that expect "not connected".
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--reset-claude-access", "--project-store-id", UUID().uuidString]
        app.keepLogQuiet(); app.launch()
        _ = app.buttons["perform.transport"].waitForExistence(timeout: 30)
        app.terminate()
        super.tearDown()
    }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    /// 84: Settings are a form, and a form holds only the rows on the screen. Asked before the sheet was open, a row was missing, and the
    /// twelve swipes that followed went past it for good. A row that is not found fails here: at another place of the form nothing can be said
    /// about the rows beside it.
    @MainActor private func show(_ row: XCUIElement, in settings: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(settings.navigationBars["Settings"].waitForExistence(timeout: 15), "Settings are open", file: file, line: line)
        settings.reach(row, in: settings.sheetBand())
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The row is there", file: file, line: line)
    }

    @MainActor func testATesterLinkTurnsOnClaudeWithoutAKey() throws {
        let app = launch(["--reset-claude-access"])
        app.open(try XCTUnwrap(URL(string: "lagrilla://claude?code=t9-uitest01")))
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15), "The link returns to the studio")
        app.terminate()

        let settings = launch(["--screen", "settings"])
        let badge = settings.descendants(matching: .any)["ai.test-access"].firstMatch
        show(badge, in: settings)
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "Settings say Claude is connected with the link's code")
        // 66 · Guideline 2.2: neutral words, nothing that reads as a test build.
        XCTAssertEqual(badge.label, "Claude connected · access code")
        XCTAssertFalse(settings.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "test access")).firstMatch.exists)
        let code = settings.textFields["ai.code"]
        show(code, in: settings)
        XCTAssertTrue(code.exists)
        XCTAssertEqual(code.value as? String, "t9-uitest01", "The link's code is saved")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "59-claude-test-access"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testABadLinkChangesNothing() throws {
        let app = launch(["--reset-claude-access"])
        app.open(try XCTUnwrap(URL(string: "lagrilla://claude?code=%3Cx%3E")))
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        app.terminate()
        let settings = launch(["--screen", "settings"])
        show(settings.descendants(matching: .any)["ai.route"].firstMatch, in: settings)
        XCTAssertFalse(settings.descendants(matching: .any)["ai.test-access"].firstMatch.exists, "An invalid code is ignored")
    }

    /// The IPA's own tester code: with nothing stored, Claude is on through the La Grilla server
    /// with no key and no link. Settings say so, and the code itself is never shown.
    @MainActor func testTheBuiltInCodeTurnsOnClaudeWithoutAKeyOrALink() {
        let settings = launch(["--reset-claude-access", "--builtin-claude", "--screen", "settings"])
        let badge = settings.descendants(matching: .any)["ai.test-access"].firstMatch
        show(badge, in: settings)
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "Settings say Claude is connected with built-in access")
        // 66 · Guideline 2.2: neutral words, nothing that reads as a test build.
        XCTAssertEqual(badge.label, "Claude connected · built-in access")
        XCTAssertFalse(settings.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "test access")).firstMatch.exists)
        let code = settings.textFields["ai.code"]
        show(code, in: settings)
        XCTAssertTrue(code.exists, "The connection is the La Grilla server")
        let value = code.value as? String ?? ""
        XCTAssertTrue(value.isEmpty || value == code.placeholderValue, "The built-in code stays out of the field: \(value.count) characters")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "59-claude-built-in-access"; shot.lifetime = .keepAlways; add(shot)
    }
}
