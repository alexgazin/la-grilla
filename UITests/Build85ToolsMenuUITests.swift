import XCTest

/// Build 85: «…» on the Grid once closed the app in the run of 25 December (UIKit of iOS 26: "Attempting to morph a view that is not in
/// the view hierarchy"). It opens and closes here as often as the time of a case allows.
final class Build85ToolsMenuUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 600 }

    @MainActor private func launch(hints: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", "grid", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (hints ? ["--hints"] : [])
        app.keepLogQuiet(); app.launch()
        return app
    }

    @MainActor private func openAndClose(_ app: XCUIApplication, _ words: String) {
        let more = app.buttons["tools.more"].firstMatch, settings = app.buttons["settings.open"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20), words)
        more.tap()
        let opened = settings.waitForExistence(timeout: 10)
        XCTAssertEqual(app.state, .runningForeground, "The app is still there. \(words)")
        XCTAssertTrue(opened, "The menu is there. \(words)")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 10), "A tap beside the menu closes it. \(words)")
    }

    /// The first opening after a launch, while the screen still settles and a hint arrives over the tools.
    @MainActor func testTheToolsMenuOpensRightAfterALaunch() {
        for round in 1...(Host.pace > 1 ? 6 : 16) {
            let app = launch(hints: round.isMultiple(of: 2))
            openAndClose(app, "Launch \(round)")
        }
    }

    @MainActor func testTheToolsMenuOpensAgainAndAgain() {
        let app = launch(hints: true)
        for round in 1...(Host.pace > 1 ? 16 : 50) { openAndClose(app, "Round \(round)") }
    }

    /// Repeat takes away the bar of actions it stands on, and Delete the button of its own menu. Both wait for the menu to close.
    @MainActor func testMenusThatTakeTheirOwnButtonAway() {
        let app = launch(hints: false)
        let number = app.buttons["grid.bar.0"].firstMatch, repeated = app.buttons["grid.selection.repeat"].firstMatch
        let label = app.descendants(matching: .any)["grid.selection"].firstMatch, clear = app.buttons["grid.selection.clear"].firstMatch
        XCTAssertTrue(number.waitForExistence(timeout: 20))
        for round in 1...3 {
            number.tap()
            XCTAssertTrue(label.waitForExistence(timeout: 10), "Round \(round): the bar is picked")
            for _ in 0..<8 {
                if repeated.exists && repeated.isHittable && repeated.frame.maxX < clear.frame.minX { break }
                let y = clear.frame.midY, origin = app.coordinate(withNormalizedOffset: .zero)
                origin.withOffset(CGVector(dx: clear.frame.minX - 16, dy: y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: label.frame.maxX + 16, dy: y)))
            }
            repeated.tap()
            let twice = app.buttons["×2"].firstMatch
            XCTAssertTrue(twice.waitForExistence(timeout: 10), "Round \(round): the menu is there")
            twice.tap()
            XCTAssertTrue(label.waitForNonExistence(timeout: 15), "Round \(round): the bars are let go")
            XCTAssertEqual(app.state, .runningForeground, "Round \(round): the app is still there")
        }
        // Not the empty bars: a tap on one opens the quick entry.
        let chord = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.' AND NOT identifier CONTAINS '.empty-'")).firstMatch
        for round in 1...2 {
            XCTAssertTrue(chord.waitForExistence(timeout: 10))
            chord.tap()
            let editor = app.navigationBars["Edit chord"], more = app.buttons["chord.more"].firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 10), "Round \(round): the chord opens")
            XCTAssertTrue(more.waitForExistence(timeout: 10), "Round \(round): a chord of the song has the menu")
            more.tap()
            let delete = app.buttons["chord.delete"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 10))
            delete.tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 15), "Round \(round): the editor closes")
            XCTAssertEqual(app.state, .runningForeground, "Round \(round): the app is still there")
        }
    }
}
