import XCTest

/// 65 · Andrey on build 64: "add vocals, at least as an option or a layer, to hear how the track sounds with a
/// voice". The track builder's "Guide vocal (sketch voice)" switch, off by default and said plainly (a synthesized
/// guide voice, not a real singer and not AI): on, the created song has a "Guide vocal" track the guide singer sings.
/// Offline and local: the boom-bap example, local suggestions, no network and no model.
final class Build65VocalUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 360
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

    /// Whole Song on this iPhone (no network, rules): with the guide vocal on, the guide singer sings the melody on
    /// "la" and "loo", so the preview's "The guide voice sings the words" is on and can be switched.
    @MainActor func testWholeSongGuideVocalOffline() {
        let app = launch(["--claude-stub", "--network-fixture=offline"])
        app.buttons["Projects"].tap()
        let card = app.buttons["project.whole-song"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        let vocal = app.switches["song.vocal"]
        scroll(to: vocal, in: app)
        XCTAssertTrue(vocal.exists && vocal.value as? String == "0", "Off by default")
        vocal.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(eventually { vocal.value as? String == "1" })
        let build = app.buttons["song.build"]
        scroll(to: build, in: app)
        build.tap()
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 45), "The song is built on this iPhone")
        let voice = app.switches["song.guide-voice"]
        scroll(to: voice, in: app)
        XCTAssertTrue(voice.exists && voice.isEnabled, "The guide vocal gives the guide syllables to sing")
        XCTAssertEqual(voice.value as? String, "1", "The guide voice sings")
        keepScreenshot("65-whole-song-guide-vocal")
    }

    // MARK: Helpers

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--project-store-id", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        return app
    }

    /// Form rows are dragged into the sheet's clear band in the left margin (`GlassReach`).
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.reach(element, in: app.sheetBand(), x: 6, attempts: 22), "Could not reach \(element.debugDescription)")
    }

    /// Whole Song's sheet scrolls in a ScrollView (`Build60SongUITests.reveal`): swipe until the element is clear of
    /// the floating bar.
    @MainActor private func scroll(to element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<14 {
            let viewport = scroll.frame.intersection(app.frame), frame = element.frame
            if element.exists, element.isHittable, frame.minY >= viewport.minY + 8, frame.maxY <= viewport.maxY - 96 { return }
            if element.exists, frame.height > 0, frame.minY < viewport.minY + 8 { scroll.swipeDown() } else { scroll.swipeUp() }
        }
    }

    @MainActor private func projectID(_ transport: XCUIElement) -> String {
        let line = (transport.value as? String ?? "").components(separatedBy: "\n").first ?? ""
        return line.split(separator: " ").first { $0.hasPrefix("project=") }.map { String($0.dropFirst("project=".count)) } ?? ""
    }

    @MainActor private func eventually(_ seconds: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds * Host.pace)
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
