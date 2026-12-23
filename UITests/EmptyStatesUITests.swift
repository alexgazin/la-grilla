import XCTest

/// U12: empty screens suggest how to start.
final class EmptyStatesUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 240 }

    @MainActor private func launch(_ screen: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", screen, "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        return app
    }

    @MainActor func testEmptyBeatOffersStepsAndDisappearsWithTheFirstHit() {
        let app = launch("empty-jam")
        let card = app.descendants(matching: .any)["empty.jam"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["empty.jam.0"].exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Stage1-empty-jam"; shot.lifetime = .keepAlways; add(shot)
        // 58-LG: the card sits at the end of Jam, under the floating console (solid over Jam). XCTest
        // calls its buttons hittable there and the tap lands on the console, so drag it up first.
        let steps = app.buttons["empty.jam.1"]
        XCTAssertTrue(app.reach(steps, in: app.studioBand(), x: 8), "Steps clear of the floating console")
        steps.tap()
        let lanes = app.descendants(matching: .any)["jam.lanes"]
        XCTAssertTrue(lanes.waitForExistence(timeout: 5), "Steps show the lanes")
        // The page stays scrolled down: the first step may sit under the floating header now.
        let step = app.buttons["jam.step.0"].firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        XCTAssertTrue(app.reach(step, in: app.studioBand(), x: 8), "The first step clear of the floating bars")
        step.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: card)], timeout: 5), .completed)
    }

    @MainActor func testEmptyPartOffersHumToMIDI() {
        let app = launch("empty-notes")
        let hum = app.buttons["empty.notes.0"]
        XCTAssertTrue(hum.waitForExistence(timeout: 15))
        hum.tap()
        XCTAssertTrue(app.navigationBars["Voice to MIDI"].waitForExistence(timeout: 8))
    }
}
