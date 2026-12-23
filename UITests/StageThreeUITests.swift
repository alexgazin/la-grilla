import XCTest

/// Stage 3: fills, variations and structure templates.
final class StageThreeUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", screen, "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { return }; app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    /// 58-LG: Jam scrolls on under the floating console. XCTest called the beat tools under it
    /// hittable, and the tap at y 864 landed on the console's Mixer tab, so the menu never opened.
    /// Jam controls are dragged into the band between the header and the console first.
    @MainActor private func revealInJam(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.reach(element, in: app.studioBand(), x: 8), "Clear of the floating header and console")
    }

    @MainActor func testFillIsItsOwnTakeAndOneUndoRemovesIt() {
        let app = launch("jam")
        let tools = app.buttons["jam.beat-tools"]
        revealInJam(tools, in: app)
        tools.tap()
        app.buttons["Add a fill at the end"].tap()
        app.buttons["Tom run"].tap()
        let fill = app.staticTexts["Fill 1"]
        revealInJam(fill, in: app)
        XCTAssertTrue(fill.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Stage3-fill-take"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: fill)], timeout: 5), .completed)
    }

    @MainActor func testVariationIsHeardThenAppliedWithOneUndo() {
        let app = launch("jam")
        let tools = app.buttons["jam.beat-tools"]
        revealInJam(tools, in: app)
        tools.tap()
        app.buttons["Variations of this beat…"].tap()
        let card = app.buttons["variations.card.0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        let play = app.buttons["variations.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 3))
        // The sheet's list runs on to the bottom edge: Play and Apply are tapped clear of it.
        XCTAssertTrue(app.reach(play, in: app.sheetBand()))
        play.tap()
        XCTAssertEqual(play.label, "Stop")
        app.buttons["variations.listen.0"].tap()
        XCTAssertEqual(play.label, "Stop", "Switching to the original keeps playing")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Stage3-variations"; shot.lifetime = .keepAlways; add(shot)
        let apply = app.buttons["variations.apply"]
        XCTAssertTrue(app.reach(apply, in: app.sheetBand()))
        apply.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: card)], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.isEnabled)
    }

    @MainActor func testTemplateAddsTheSectionsAfterTheMusic() {
        let app = launch("grid")
        app.buttons["sections.open"].tap()
        let open = app.buttons["form.open"]
        reveal(open, in: app)
        open.tap()
        let short = app.buttons["form.template.4"]
        reveal(short, in: app)
        short.tap()
        XCTAssertTrue(app.buttons["form.open"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["16 bars"].waitForExistence(timeout: 5), "4 sections of 4 bars")
    }
}
