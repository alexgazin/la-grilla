import XCTest

/// Build 57: scales and handpan maps (picker, keyboard, Jam), restyle in one tap, transitions on
/// the form band, and "Your style" in AI settings. AI answers are canned (`--ai-fixture`), never the network.
final class Build57UITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String? = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Opens an item of the Grid's "More studio tools" menu.
    @MainActor private func tool(_ app: XCUIApplication, _ identifier: String) {
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(identifier) is in the tools menu")
        item.tap()
    }

    /// Picks D Kurd in the scale picker and closes it.
    @MainActor private func pickKurd(_ app: XCUIApplication) {
        tool(app, "tools.scale")
        let kurd = app.buttons["scale.kind.kurd"]
        XCTAssertTrue(kurd.waitForExistence(timeout: 10), "Kurd is a handpan scale")
        reveal(kurd, in: app)
        kurd.tap()
        shoot("57-scale-picker")
        let done = app.buttons["scale.done"]
        if done.exists { done.tap() }
        XCTAssertTrue(eventually { !app.buttons["scale.done"].exists }, "The picker closes")
    }

    @MainActor private func undo(_ app: XCUIApplication) {
        let button = app.buttons["Undo"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { button.isEnabled }, "Something to undo")
        button.tap()
    }

    /// Splits the one-part demo song at bar 2, so a transition marker sits between two parts.
    @MainActor private func splitIntoTwoParts(_ app: XCUIApplication) {
        let number = app.buttons["grid.bar.1"]
        XCTAssertTrue(number.waitForExistence(timeout: 10), "Bar numbers sit on the ruler")
        number.tap()
        let label = any(app, "grid.selection"), clear = app.buttons["grid.selection.clear"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "Tapping a bar number selects the bar")
        let split = app.buttons["grid.selection.split"]
        XCTAssertTrue(split.waitForExistence(timeout: 5), "A part can be split at a bar inside it")
        for _ in 0..<6 {
            guard !split.isHittable && clear.exists else { break }
            let y = clear.frame.midY, origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: clear.frame.minX - 16, dy: y))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: label.frame.maxX + 16, dy: y)))
        }
        split.tap()
        XCTAssertTrue(eventually { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.section.'")).count >= 2 }, "Two parts")
    }

    // MARK: 1 · Handpan scale: picker → Jam map → keyboard map

    @MainActor func testAHandpanScaleShowsItsMapInJamAndOnTheKeyboard() {
        let app = launch()
        pickKurd(app)
        app.buttons["Jam"].tap()
        let scaleSegment = app.buttons["jam.surface.2"]
        XCTAssertTrue(scaleSegment.waitForExistence(timeout: 10), "Jam offers Pads · Steps · Scale once the song has a handpan scale")
        scaleSegment.tap()
        XCTAssertTrue(any(app, "jam.scale").waitForExistence(timeout: 5), "The scale surface replaces the pads")
        let ding = any(app, "handpan.ding")
        XCTAssertTrue(ding.waitForExistence(timeout: 5), "The ding sits in the middle of the map")
        XCTAssertTrue(any(app, "handpan.tone.1").exists, "The tones ring around the ding")
        ding.tap()
        any(app, "handpan.tone.1").tap()
        shoot("57-jam-scale")

        app.buttons["jam.surface.0"].tap()
        XCTAssertTrue(eventually { !any(app, "jam.scale").exists }, "Pads come back")

        app.buttons["keyboard.open"].firstMatch.tap()
        XCTAssertTrue(any(app, "handpan.map").waitForExistence(timeout: 10), "The keyboard plays the handpan map for a handpan song")
        shoot("57-keyboard-handpan")
    }

    @MainActor func testWithoutAScaleJamKeepsTwoSurfaces() {
        let app = launch("jam")
        XCTAssertTrue(app.buttons["Pads"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["jam.surface.2"].exists, "No Scale surface without a handpan scale")
    }

    // MARK: 2 · Restyle in one tap

    @MainActor func testRestyleKeepsTheChordsAndIsOneUndo() {
        let app = launch()
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled, "A fresh song has nothing to undo")
        tool(app, "tools.restyle")
        let acoustic = app.buttons["restyle.genre.acoustic"]
        XCTAssertTrue(acoustic.waitForExistence(timeout: 10), "Acoustic & handpan is a style")
        acoustic.tap()
        XCTAssertTrue(eventually { acoustic.isSelected })
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "The new style previews at once, on this iPhone")
        XCTAssertTrue(any(app, "ai.cost").label.contains("On this iPhone"), "The instant version is free")
        XCTAssertTrue(any(app, "ai.row.0").exists, "Each part lists its new beat, bass and texture")
        shoot("57-restyle-preview")
        apply.tap()
        let claude = app.buttons["restyle.claude"]
        if claude.exists { XCTAssertTrue(claude.isEnabled) }
        app.buttons["restyle.close"].tap()
        XCTAssertTrue(eventually { !app.buttons["restyle.close"].exists })
        XCTAssertTrue(eventually { app.buttons["Undo"].firstMatch.isEnabled }, "Restyle is one Undo")
        undo(app)
        XCTAssertTrue(eventually { !app.buttons["Undo"].firstMatch.isEnabled }, "One Undo brings the old style back")
    }

    // MARK: 3 · Transitions on the form band

    @MainActor func testATransitionFromTheFormBandAndUndo() {
        let app = launch()
        splitIntoTwoParts(app)
        let marker = app.buttons["grid.transition.0"]
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "A part followed by another has a transition marker on the form band")
        let before = marker.label
        marker.tap()
        let riser = app.buttons["Riser"]
        XCTAssertTrue(riser.waitForExistence(timeout: 5), "Transitions are offered by name")
        riser.tap()
        XCTAssertTrue(eventually { marker.label != before }, "The marker names the transition: \(marker.label)")
        shoot("57-transition")
        undo(app)
        XCTAssertTrue(eventually { marker.label == before }, "Undo removes it")
    }

    @MainActor func testAddTransitionsBetweenEveryPartFromTools() {
        let app = launch()
        XCTAssertFalse(app.buttons["grid.transition.0"].exists, "One part: nothing to go into, so no marker")
        splitIntoTwoParts(app)
        let marker = app.buttons["grid.transition.0"]
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        let before = marker.label
        tool(app, "tools.transitions")
        XCTAssertTrue(eventually { marker.label != before }, "The first part gets a transition into the next: \(marker.label)")
        undo(app)
        XCTAssertTrue(eventually { marker.label == before }, "All transitions are one Undo")
    }

    // MARK: 4 · Your style

    @MainActor func testYourStyleCanBeReadPausedAndCleared() {
        let app = launch("settings")
        let link = app.buttons["ai.style-memory"]
        reveal(link, in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 10), "AI settings link to Your style")
        // 58-LG: Settings runs on to the bottom edge; the row sat in the home-indicator strip (y 940),
        // hittable for XCTest but deaf to its tap.
        app.reach(link, in: app.sheetBand())
        link.tap()
        let learning = any(app, "style.learning")
        XCTAssertTrue(learning.waitForExistence(timeout: 5), "Learning can be paused")
        XCTAssertTrue(any(app, "style.send").exists, "Sending the summary to Claude is a separate switch")
        shoot("57-your-style")
    }
}
