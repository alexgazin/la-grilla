import XCTest

/// Pocket beat layers: Mute keeps the hits, Clear removes one layer, one Undo restores it.
final class DrumLayersUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    /// The project entries sit near the end of the (lazy) settings list.
    @MainActor private func settingsEntry(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let button = app.buttons[identifier]
        for _ in 0..<12 { if button.exists && button.isHittable { break }; app.swipeUp() }
        // 58-LG: the list runs on to the bottom edge; a row in the home-indicator strip takes no tap.
        app.reach(button, in: app.sheetBand())
        XCTAssertTrue(button.isHittable, identifier)
        return button
    }

    /// 58-LG: Jam scrolls on under the floating console (solid over Jam). XCTest calls a layer row
    /// under it hittable and its tap lands on the console (the Mixer tab, the transport), so the row
    /// is dragged up into the band between the header and the console first, in the pads' margin.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.reach(element, in: app.studioBand(), x: 8), "Clear of the floating header and console")
    }

    @MainActor func testMuteSoloAndClearALayerWithOneUndo() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", "jam", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        let layers = app.descendants(matching: .any)["jam.layers"]
        XCTAssertTrue(layers.waitForExistence(timeout: 8), "The demo beat shows its layers")
        let mute = app.buttons["jam.layer.mute.0"]
        reveal(mute, in: app)
        XCTAssertEqual(mute.value as? String, "Off")
        mute.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'On'"), object: mute)], timeout: 5), .completed)
        // Muting keeps the layer listed; clearing removes it.
        let more = app.buttons["jam.layer.more.0"]
        reveal(more, in: app)
        more.tap()
        let clear = app.buttons["Clear layer"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        // The muted pad stays listed (0 hits) until it is unmuted.
        XCTAssertTrue(app.staticTexts["0 hits"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Layers46-cleared-kick"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["0 hits"])], timeout: 5), .completed)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Off'"), object: mute)], timeout: 5), .completed)
    }

    @MainActor func testDeleteOnlyTheLastRecordedTakeKeepsTheProgrammedBeat() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", "jam", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        app.buttons["Record drums"].tap()
        XCTAssertTrue(app.staticTexts["REC · DRUMS"].waitForExistence(timeout: 8))
        // Clap is not in the demo beat, so every hit is new material of this take.
        for _ in 0..<3 { app.buttons["Clap"].tap(); Thread.sleep(forTimeInterval: 0.3) }
        app.buttons["Finish drum take"].tap()
        let deleteLast = app.buttons["jam.takes.delete-last"]
        reveal(deleteLast, in: app)
        XCTAssertTrue(app.staticTexts["Take 1"].exists)
        XCTAssertTrue(app.buttons["jam.layer.mute.4"].exists, "The take's clap is a layer")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Takes46-recorded-take"; shot.lifetime = .keepAlways; add(shot)
        deleteLast.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["jam.layer.mute.4"])], timeout: 5), .completed)
        XCTAssertFalse(app.staticTexts["Take 1"].exists)
        XCTAssertTrue(app.buttons["jam.layer.mute.0"].exists, "The programmed kick is untouched")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Take 1"].waitForExistence(timeout: 5), "One Undo brings the take back")
    }

    /// 84: "Undo pass" follows the pass: grey before the first hit, ready after it, grey again when the hits are taken back. With large type
    /// the pads are plain buttons and nothing else on the screen changes with a hit: there it stayed grey until the loop came round.
    @MainActor func testUndoPassFollowsTheHitsAlsoWithLargeType() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", "jam", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        app.buttons["Record drums"].tap()
        let undo = app.buttons["jam.undo-pass"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        XCTAssertFalse(undo.isEnabled, "Nothing is recorded yet")
        let kick = app.buttons["jam.pad.0"]
        for _ in 0..<6 { if kick.exists, kick.isHittable { break }; app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        kick.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: undo)], timeout: 5), .completed,
                       "A recorded hit can be taken back at once")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "84-undo-pass-large-type"; shot.lifetime = .keepAlways; add(shot)
        for _ in 0..<6 { if undo.isHittable { break }; app.scrollViews.firstMatch.swipeDown(velocity: .slow) }
        undo.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: undo)], timeout: 5), .completed,
                       "Nothing is left to take back")
        app.buttons["Finish drum take"].tap()
    }

    /// U8: a deleted take waits in Recently deleted and comes back in one step.
    @MainActor func testDeletedTakeComesBackFromRecentlyDeleted() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", "jam", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        app.buttons["Record drums"].tap()
        XCTAssertTrue(app.staticTexts["REC · DRUMS"].waitForExistence(timeout: 8))
        for _ in 0..<3 { app.buttons["Clap"].tap(); Thread.sleep(forTimeInterval: 0.3) }
        app.buttons["Finish drum take"].tap()
        let deleteLast = app.buttons["jam.takes.delete-last"]
        reveal(deleteLast, in: app)
        deleteLast.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["Take 1"])], timeout: 5), .completed)
        app.staticTexts["studio.tempo"].tap()
        settingsEntry(app, "settings.trash").tap()
        let restore = app.buttons["trash.restore.0"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Stage1-recently-deleted"; shot.lifetime = .keepAlways; add(shot)
        restore.tap()
        XCTAssertTrue(app.staticTexts["trash.empty"].waitForExistence(timeout: 5))
        app.buttons["trash.close"].tap()
        let take = app.staticTexts["Take 1"]
        for _ in 0..<10 { if take.exists { break }; app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(take.waitForExistence(timeout: 5), "The take is back with its hits")
        XCTAssertTrue(app.buttons["jam.layer.mute.4"].exists)
    }
}
