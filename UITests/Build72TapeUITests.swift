import XCTest

/// 72 · «Лента»: tapes of different lengths, the head's character, timing, slow changes, Claude, pedals and the stage
/// screen open and answer, and each is captured (RU and EN) for the build notes.
final class Build72TapeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    // 84: one case for each language. Both in one took 415 s on a quick machine and more than the ten minutes allowed on a slow one.
    @MainActor func testTapePanelsInRussian() { panels(language: "ru", locale: "ru_RU") }
    @MainActor func testTapePanelsInEnglish() { panels(language: "en", locale: "en_US") }

    @MainActor private func panels(language: String, locale: String) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = XCUIApplication.tapeArguments(language: language, locale: locale)
        app.keepLogQuiet()
        app.launch()
        let main = app.buttons["tape.main"]
        guard main.waitForExistence(timeout: 30) else { XCTFail("The tape screen did not open (\(language))"); return }
        Thread.sleep(forTimeInterval: 2)
        let add = app.buttons["tape.add-tape"]
        if add.waitForExistence(timeout: 5) { add.tap() }
        XCTAssertTrue(app.buttons["tape.tape.1"].waitForExistence(timeout: 5), "A second tape appears")
        Thread.sleep(forTimeInterval: 1)
        shot("Tape72-\(language)-1-tapes")
        app.buttons["tape.tape.0"].tap()
        reveal(app, "tape.claude.field")
        shot("Tape72-\(language)-2-claude")
        reveal(app, "tape.head.0")
        app.buttons["tape.head.0"].tap()
        reveal(app, "tape.character")
        shot("Tape72-\(language)-3-character")
        reveal(app, "tape.journey")
        shot("Tape72-\(language)-4-slow")
        reveal(app, "tape.sync")
        shot("Tape72-\(language)-5-timing")
        reveal(app, "tape.calibrate")
        shot("Tape72-\(language)-6-latency")
        command(language == "ru" ? "Педали и клавиши" : "Pedals and keys", in: app)
        let done = app.navigationBars.buttons[language == "ru" ? "Готово" : "Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "The pedals open (\(language))")
        Thread.sleep(forTimeInterval: 1)
        shot("Tape72-\(language)-7-pedals")
        if done.exists { done.tap() }
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "The pedals close (\(language))")
        command(language == "ru" ? "Экран сцены" : "Stage screen", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["tape.stage.main"].waitForExistence(timeout: 8) || app.buttons[language == "ru" ? "Тормоз" : "Brake"].waitForExistence(timeout: 2), "The stage screen opens")
        Thread.sleep(forTimeInterval: 1.5)
        shot("Tape72-\(language)-8-stage")
        // 84: on stage a downward swipe does not close the tape and stop the sound.
        app.swipeDown()
        XCTAssertTrue(app.buttons[language == "ru" ? "Тормоз" : "Brake"].waitForExistence(timeout: 5), "A swipe leaves the stage screen open (\(language))")
        app.terminate()
    }

    /// Picks a command of the «…» menu, which stands in the header at the top of the page.
    @MainActor private func command(_ title: String, in app: XCUIApplication) {
        let more = app.buttons["tape.more"], item = app.buttons[title]
        app.reach(more, in: app.tapeBand(), attempts: 24)
        more.tap()
        XCTAssertTrue(item.waitForExistence(timeout: 5), "«\(title)» is in the menu")
        if item.exists { item.tap() }
    }

    /// Scrolls the page until the element is on screen.
    @MainActor private func reveal(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(app.reach(app.descendants(matching: .any)[id].firstMatch, in: app.tapeBand(), attempts: 24), "\(id) is on the page")
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor private func shot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
