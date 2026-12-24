import XCTest

/// 71 · «Лента»: the tape screen opens with the demo phrase, presets, heads and scenes answer, and every part of the
/// screen is captured (RU and EN) for the build notes.
final class Build71TapeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    // 84: one case for each language, as in Build72TapeUITests: a case may take ten minutes.
    @MainActor func testTapeScreenInRussian() { screen(language: "ru", locale: "ru_RU") }
    @MainActor func testTapeScreenInEnglish() { screen(language: "en", locale: "en_US") }

    @MainActor private func screen(language: String, locale: String) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = XCUIApplication.tapeArguments(language: language, locale: locale)
        app.keepLogQuiet()
        app.launch()
        let main = app.buttons["tape.main"]
        guard main.waitForExistence(timeout: 30) else { XCTFail("The tape screen did not open (\(language))"); return }
        Thread.sleep(forTimeInterval: 2.5)
        shot("Tape-\(language)-1-ring")
        choose("generative", in: app, language)
        Thread.sleep(forTimeInterval: 1)
        shot("Tape-\(language)-2-generative")
        let head = app.buttons["tape.head.1"]
        app.reach(head, in: app.tapeBand())
        head.tap()
        XCTAssertTrue(becomes(head, NSPredicate(format: "selected == true")), "The second head is chosen (\(language))")
        shot("Tape-\(language)-3-heads")
        // A stored scene says so; with both stored the tape can glide between them.
        let sceneA = app.buttons["tape.scene.A"], sceneB = app.buttons["tape.scene.B"]
        app.reach(sceneA, in: app.tapeBand())
        let empty = sceneB.value as? String ?? ""
        sceneA.tap()
        XCTAssertTrue(becomes(sceneA, NSPredicate(format: "value != %@", empty)), "Scene A is stored (\(language))")
        sceneB.tap()
        XCTAssertTrue(becomes(sceneB, NSPredicate(format: "value != %@", empty)), "Scene B is stored (\(language))")
        XCTAssertTrue(app.sliders["tape.morph"].isEnabled, "The tape can glide from A to B (\(language))")
        shot("Tape-\(language)-4-scenes")
        app.reach(app.descendants(matching: .any)["tape.sync"].firstMatch, in: app.tapeBand())
        Thread.sleep(forTimeInterval: 1)
        shot("Tape-\(language)-5-knobs")
        app.reach(app.buttons["tape.print"], in: app.tapeBand())
        Thread.sleep(forTimeInterval: 1)
        shot("Tape-\(language)-6-keep")
        choose("shimmer", in: app, language)
        app.reach(main, in: app.tapeBand())
        Thread.sleep(forTimeInterval: 1)
        shot("Tape-\(language)-7-shimmer")
        XCTAssertTrue(main.isHittable, "The big button is back in sight (\(language))")
        app.terminate()
    }

    /// Taps a preset: the page is brought to the strip of presets by its title, then the strip to the preset.
    @MainActor private func choose(_ preset: String, in app: XCUIApplication, _ language: String) {
        let chip = app.buttons["tape.preset.\(preset)"], window = app.windows.firstMatch.frame
        app.reach(app.staticTexts[language == "ru" ? "ПРЕСЕТЫ" : "PRESETS"], in: app.tapeBand())
        for _ in 0..<10 {
            let frame = chip.frame
            if frame.minX >= window.minX + 8 && frame.maxX <= window.maxX - 8 { break }
            let ahead = frame.midX > window.midX, y = (frame.midY - window.minY) / window.height
            app.coordinate(withNormalizedOffset: CGVector(dx: ahead ? 0.8 : 0.2, dy: y))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: ahead ? 0.25 : 0.75, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        chip.tap()
        XCTAssertTrue(becomes(chip, NSPredicate(format: "selected == true")), "The preset \(preset) is on the tape (\(language))")
    }

    @MainActor private func becomes(_ element: XCUIElement, _ state: NSPredicate) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: state, object: element)], timeout: 5) == .completed
    }

    @MainActor private func shot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The Tape screen for its tests (71, 72).
extension XCUIApplication {
    /// Opens the Tape with the demo phrase playing. The ring turns for as long as it plays, and here it is drawn as in Low Power
    /// Mode: at the full rate the simulator's drawing left the queries no time. That was so on the Intel machines, and on
    /// 24 December on an ARM machine with three cores as well, where one look at the big button took five minutes.
    static func tapeArguments(language: String, locale: String) -> [String] {
        ["--uitesting", "--sheet", "tapeLooper", "--tape-demo", "-AppleLanguages", "(\(language))", "-AppleLocale", locale, "--low-power"]
    }

    /// Where a control of the Tape can be tapped. The screen has no bars: its header scrolls away with the rest.
    @MainActor func tapeBand() -> ClosedRange<CGFloat> {
        let window = windows.firstMatch.frame
        return (window.minY + 60)...(window.maxY - XCUIApplication.homeIndicatorStrip)
    }
}
