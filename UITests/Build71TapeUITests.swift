import XCTest

/// 71 · «Лента»: the tape screen opens with the demo phrase, presets, heads and scenes answer, and every part of the
/// screen is captured (RU and EN) for the build notes.
final class Build71TapeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    @MainActor func testTapeScreenAndScreenshots() {
        for (language, locale) in [("ru", "ru_RU"), ("en", "en_US")] {
            XCUIDevice.shared.orientation = .portrait
            let app = XCUIApplication()
            app.launchArguments = ["--uitesting", "--sheet", "tapeLooper", "--tape-demo", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            app.launch()
            let main = app.buttons["tape.main"]
            guard main.waitForExistence(timeout: 30) else { XCTFail("The tape screen did not open (\(language))"); continue }
            Thread.sleep(forTimeInterval: 2.5)
            shot("Tape-\(language)-1-ring")
            let generative = app.buttons["tape.preset.generative"]
            if generative.waitForExistence(timeout: 5) {
                // The chip may sit past the edge of the preset strip: scroll the strip first.
                var tries = 0
                while !generative.isHittable && tries < 6 { if app.buttons["tape.preset.phasing"].isHittable { app.buttons["tape.preset.phasing"].swipeLeft() } else { app.swipeUp(velocity: .slow) }; tries += 1 }
                generative.tap()
            }
            Thread.sleep(forTimeInterval: 2)
            shot("Tape-\(language)-2-generative")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            let head = app.buttons["tape.head.1"]
            if head.waitForExistence(timeout: 5) { head.tap() }
            Thread.sleep(forTimeInterval: 1)
            shot("Tape-\(language)-3-heads")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            let sceneA = app.buttons["tape.scene.A"]
            if sceneA.waitForExistence(timeout: 5), sceneA.isHittable {
                sceneA.tap()
                let surprise = app.buttons["tape.surprise"]
                if surprise.exists, surprise.isHittable { surprise.tap() }
                if app.buttons["tape.scene.B"].isHittable { app.buttons["tape.scene.B"].tap() }
            }
            Thread.sleep(forTimeInterval: 1)
            shot("Tape-\(language)-4-scenes")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            shot("Tape-\(language)-5-knobs")
            app.swipeUp(); app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            shot("Tape-\(language)-6-keep")
            app.swipeDown(); app.swipeDown(); app.swipeDown(); app.swipeDown(); app.swipeDown()
            let shimmer = app.buttons["tape.preset.shimmer"]
            if shimmer.waitForExistence(timeout: 3) {
                var tries = 0
                while !shimmer.isHittable && tries < 6 { if app.buttons["tape.preset.unison"].isHittable { app.buttons["tape.preset.unison"].swipeLeft() } else { app.swipeUp(velocity: .slow) }; tries += 1 }
                if shimmer.isHittable { shimmer.tap() }
            }
            Thread.sleep(forTimeInterval: 2)
            shot("Tape-\(language)-7-shimmer")
            XCTAssertTrue(main.exists)
            app.terminate()
        }
    }

    @MainActor private func shot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
