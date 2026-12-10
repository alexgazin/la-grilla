import XCTest

/// 65 · Andrey on build 64: "add vocals, at least as an option or a layer, to hear how the track sounds with a
/// voice". The track builder's "Guide vocal (sketch voice)" switch, off by default and said plainly (a synthesized
/// guide voice, not a real singer and not AI): on, the created song has a "Guide vocal" track the guide singer sings.
/// Offline and local: the boom-bap example, local suggestions, no network and no model.
final class Build65VocalUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    @MainActor func testBuilderGuideVocalSwitchAddsAGuideVocalTrack() {
        let app = launch()
        let transport = app.buttons["perform.transport"]
        let old = projectID(transport)
        app.buttons["assistant.open"].tap()
        let builder = app.buttons["Build a track"]
        XCTAssertTrue(builder.waitForExistence(timeout: 8))
        builder.tap()
        let example = app.buttons["Try a boom-bap arrangement"]
        XCTAssertTrue(example.waitForExistence(timeout: 8))
        example.tap()
        app.buttons["Suggest settings"].tap()
        let feedback = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Local suggestions")).firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 8))
        // Off by default, with its honest label.
        let vocal = app.switches["builder.vocal"]
        reveal(vocal, in: app)
        XCTAssertTrue(vocal.exists, "The guide vocal switch is in the builder")
        XCTAssertEqual(vocal.value as? String, "0", "Off by default")
        let honest = NSPredicate(format: "label CONTAINS %@", "not a real singer and not AI")
        XCTAssertTrue(vocal.label.contains("Guide vocal (sketch voice)") || app.staticTexts["Guide vocal (sketch voice)"].exists, vocal.label)
        XCTAssertTrue(vocal.label.contains("not a real singer and not AI") || app.staticTexts.matching(honest).firstMatch.exists, vocal.label)
        vocal.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(eventually { vocal.value as? String == "1" }, "The switch turns on")
        keepScreenshot("65-builder-guide-vocal")
        let save = app.buttons["builder.create"]
        reveal(save, in: app)
        save.tap()
        XCTAssertTrue(eventually(20) { let id = self.projectID(transport); return !id.isEmpty && id != old }, "Create makes the song")
        // The song has the guide vocal: its own track in the mixer.
        app.buttons["Mixer"].tap()
        let strip = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label == %@", "Mute Guide vocal", "Gain Guide vocal")).firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "The mixer shows the Guide vocal track")
        keepScreenshot("65-guide-vocal-track")
    }

    // MARK: Helpers

    @MainActor private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--project-store-id", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        return app
    }

    /// Form rows are dragged into the sheet's clear band in the left margin (`GlassReach`).
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.reach(element, in: app.sheetBand(), x: 6, attempts: 22), "Could not reach \(element.debugDescription)")
    }

    @MainActor private func projectID(_ transport: XCUIElement) -> String {
        let line = (transport.value as? String ?? "").components(separatedBy: "\n").first ?? ""
        return line.split(separator: " ").first { $0.hasPrefix("project=") }.map { String($0.dropFirst("project=".count)) } ?? ""
    }

    @MainActor private func eventually(_ seconds: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
