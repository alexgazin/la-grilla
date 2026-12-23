import XCTest

/// 60 · The first screen "Where shall we start?" (design §9, §16): three paths that play without a
/// key or the network (Compose, Beat, Sing), the "Whole song with Claude" card, the tour and "What
/// La Grilla can do" with the five pages of 57, and an accessibility audit of the new screens. The
/// old identifiers stay: `StudioTests`, `SplashScreenTests` and `InterfaceWaveUITests` pass unchanged.
final class Build60OnboardingUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--respect-welcome", "--show-welcome", "--project-store-id", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<10 {
            if element.exists, element.isHittable { return }
            scroll.swipeUp()
        }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testFirstScreen() {
        let app = launch()
        XCTAssertTrue(app.buttons["welcome.skip"].isHittable, "Skip stays in the toolbar")
        XCTAssertTrue(any(app, "welcome.question").exists)
        for path in ["compose", "beat", "sing"] {
            XCTAssertTrue(app.buttons["welcome.path.\(path)"].exists, "The \(path) path")
        }
        XCTAssertTrue(app.buttons["welcome.path.compose"].label.contains("30"), "Each path says it plays in 30 s")
        XCTAssertTrue(app.buttons["welcome.whole-song"].exists, "The Whole song card")
        XCTAssertTrue(app.buttons["welcome.tour"].exists)
        shoot("60-first-screen")
        let start = app.buttons["welcome.start"]
        reveal(start, in: app)
        XCTAssertTrue(start.exists, "Start with an empty song stays")
        app.buttons["welcome.skip"].tap()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 10))
    }

    @MainActor func testComposePath() {
        let app = launch()
        app.buttons["welcome.path.compose"].tap()
        // 84: the sheet opens at half height and the progressions are further down its Chords page.
        XCTAssertTrue(any(app, "backing.cursor").waitForExistence(timeout: 20) || app.navigationBars.firstMatch.exists, "Backing opens")
        let progressions = any(app, "backing.progressions")
        if !progressions.waitForExistence(timeout: 5) { app.reach(progressions, in: app.sheetBand()) }
        XCTAssertTrue(progressions.waitForExistence(timeout: 5), "Backing opens on its Chords page with progressions to hold")
    }

    @MainActor func testBeatPath() {
        let app = launch()
        app.buttons["welcome.path.beat"].tap()
        XCTAssertTrue(app.navigationBars["Beat machine"].waitForExistence(timeout: 20), "The Beat machine opens over Jam")
        app.buttons["beat.close"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'jam.pad.'")).firstMatch.waitForExistence(timeout: 10), "Jam is underneath")
    }

    @MainActor func testSingPath() {
        let app = launch()
        app.buttons["welcome.path.sing"].tap()
        XCTAssertTrue(app.navigationBars["Audio tracks"].waitForExistence(timeout: 20), "Sing opens the vocal studio")
        let voice = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Voice'")).firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 10), "A Voice track is ready; the microphone is asked only on Record")
    }

    @MainActor func testTourAndMore() {
        let app = launch()
        app.buttons["welcome.tour"].tap()
        let number = app.staticTexts["tour.number"]
        XCTAssertTrue(number.waitForExistence(timeout: 20) && number.label == "STEP 1 OF 5", "The tour starts as before")
        let again = launch()
        let more = again.buttons["welcome.more"]
        reveal(more, in: again)
        more.tap()
        XCTAssertTrue(any(again, "welcome.pages").waitForExistence(timeout: 10), "The five pages of 57 moved to What La Grilla can do")
    }

    @MainActor func testAccessibilityAudit() throws {
        let app = launch(["--claude-stub"])
        for kinds in Host.audits(.sufficientElementDescription, .hitRegion, .textClipped) { try app.performAccessibilityAudit(for: kinds) }
        app.buttons["welcome.whole-song"].tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 15))
        // The request, then the preview of a canned whole song.
        for kinds in Host.audits(.sufficientElementDescription, .hitRegion) { try app.performAccessibilityAudit(for: kinds) }
        app.buttons["song.build"].tap()
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 40))
        for kinds in Host.audits(.sufficientElementDescription, .hitRegion) { try app.performAccessibilityAudit(for: kinds) }
    }
}
