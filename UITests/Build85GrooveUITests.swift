import XCTest

/// 85 · Ghost notes, swing and the snare's place: one tap from the pads, from the search field and on the backing sheet's Rhythm page. A drag
/// is one step of Undo, and the song plays on while the drums change.
final class Build85GrooveUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    /// "80%", "+18 ms later": the number a slider says.
    @MainActor private func number(_ slider: XCUIElement) -> Int? {
        Int((slider.value as? String ?? "").filter(\.isNumber))
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testGhostNotesSwingAndSnareWhileTheSongPlays() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", "jam",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        let entry = app.buttons["jam.groove"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "The pads' screen has the way in")
        XCTAssertTrue(app.reach(entry, in: app.studioBand()))
        entry.tap()

        let ghosts = app.sliders["groove.ghosts"].firstMatch, swing = app.sliders["groove.swing"].firstMatch, snare = app.sliders["groove.snare"].firstMatch
        XCTAssertTrue(ghosts.waitForExistence(timeout: 10))
        XCTAssertEqual(ghosts.value as? String, "As written", "A song from before plays its beat as it was written")
        let play = app.buttons["groove.listen"].firstMatch
        play.tap()
        XCTAssertTrue(eventually(15) { play.label == "Stop" }, "The song plays")

        ghosts.adjust(toNormalizedSliderPosition: 0.8)
        XCTAssertTrue(eventually { (self.number(ghosts) ?? 0) >= 60 }, "Ghost notes: \(String(describing: ghosts.value))")
        XCTAssertEqual(play.label, "Stop", "The song plays on")
        shoot("85-groove")
        app.buttons["groove.undo"].firstMatch.tap()
        XCTAssertTrue(eventually { ghosts.value as? String == "As written" }, "One drag is one Undo: \(String(describing: ghosts.value))")

        app.reach(swing, in: app.sheetBand())
        swing.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertTrue(eventually { (swing.value as? String ?? "").hasSuffix("%") }, "Swing: \(String(describing: swing.value))")
        app.reach(snare, in: app.sheetBand())
        XCTAssertEqual(snare.value as? String, "On the grid")
        snare.adjust(toNormalizedSliderPosition: 0.8)
        XCTAssertTrue(eventually { (snare.value as? String ?? "").hasSuffix("ms later") && (self.number(snare) ?? 0) >= 12 }, "The snare lies back: \(String(describing: snare.value))")
        let late = snare.value as? String ?? "?"
        XCTAssertEqual(play.label, "Stop", "The song still plays")
        play.tap()
        app.sheetClose("groove").tap()
        XCTAssertTrue(ghosts.waitForNonExistence(timeout: 10))
        XCTAssertTrue(eventually { entry.label.contains(late) }, "The row says what the drums do: \(entry.label)")

        // By its name, from anywhere.
        app.buttons["commands.open"].firstMatch.tap()
        let command = app.textFields["commands.field"]
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        command.enter("ghost notes")
        XCTAssertTrue(snare.waitForExistence(timeout: 10), "The search field opens the same controls")
        XCTAssertEqual(snare.value as? String, late)
        app.sheetClose("groove").tap()
        XCTAssertTrue(snare.waitForNonExistence(timeout: 10))

        // And beside the drummer.
        app.buttons["Grid"].firstMatch.tap()
        let backing = app.buttons["backing.open"].firstMatch
        XCTAssertTrue(backing.waitForExistence(timeout: 10))
        backing.tap()
        let rhythm = app.buttons["backing.page.2"]
        XCTAssertTrue(rhythm.waitForExistence(timeout: 10))
        rhythm.tap()
        let row = app.buttons["backing.groove"].firstMatch
        XCTAssertTrue(app.reach(row, in: app.sheetBand()), "The Rhythm page has the same controls")
        if row.value as? String != "Expanded" { row.tap() }
        XCTAssertTrue(app.reach(snare, in: app.sheetBand()), "They open in place")
        XCTAssertEqual(snare.value as? String, late)
        shoot("85-groove-rhythm-page")
    }
}
