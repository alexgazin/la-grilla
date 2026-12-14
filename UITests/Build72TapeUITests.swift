import XCTest

/// 72 · «Лента»: tapes of different lengths, the head's character, timing, slow changes, Claude, pedals and the stage
/// screen open and answer, and each is captured (RU and EN) for the build notes.
final class Build72TapeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    @MainActor func testTapeBuild72Panels() {
        for (language, locale) in [("ru", "ru_RU"), ("en", "en_US")] {
            XCUIDevice.shared.orientation = .portrait
            let app = XCUIApplication()
            app.launchArguments = ["--uitesting", "--sheet", "tapeLooper", "--tape-demo", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            app.launch()
            let main = app.buttons["tape.main"]
            guard main.waitForExistence(timeout: 30) else { XCTFail("The tape screen did not open (\(language))"); continue }
            Thread.sleep(forTimeInterval: 2)
            let add = app.buttons["tape.add-tape"]
            if add.waitForExistence(timeout: 5) { add.tap() }
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(app.buttons["tape.tape.1"].waitForExistence(timeout: 5), "A second tape appears")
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
            reveal(app, "tape.backing")
            shot("Tape72-\(language)-6-latency")
            for _ in 0..<12 { app.swipeDown() }
            let more = app.buttons["tape.more"]
            if more.waitForExistence(timeout: 5) {
                more.tap()
                let pedals = app.buttons[language == "ru" ? "Педали и клавиши" : "Pedals and keys"]
                if pedals.waitForExistence(timeout: 5) {
                    pedals.tap()
                    Thread.sleep(forTimeInterval: 1.5)
                    shot("Tape72-\(language)-7-pedals")
                    let done = app.navigationBars.buttons.element(boundBy: 0)
                    if done.exists { done.tap() }
                    Thread.sleep(forTimeInterval: 1)
                }
            }
            if more.waitForExistence(timeout: 5) {
                more.tap()
                let stage = app.buttons[language == "ru" ? "Экран сцены" : "Stage screen"]
                if stage.waitForExistence(timeout: 5) {
                    stage.tap()
                    XCTAssertTrue(app.descendants(matching: .any)["tape.stage.main"].waitForExistence(timeout: 8) || app.buttons[language == "ru" ? "Тормоз" : "Brake"].waitForExistence(timeout: 2), "The stage screen opens")
                    Thread.sleep(forTimeInterval: 1.5)
                    shot("Tape72-\(language)-8-stage")
                }
            }
            app.terminate()
        }
    }

    /// Scrolls down until the element is on screen.
    @MainActor private func reveal(_ app: XCUIApplication, _ id: String) {
        let element = app.descendants(matching: .any)[id]
        var tries = 0
        let screen = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 80)
        while !(element.exists && screen.intersects(element.frame) && element.frame.minY < screen.maxY - 60) && tries < 10 {
            app.swipeUp(velocity: .slow); tries += 1
        }
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor private func shot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
