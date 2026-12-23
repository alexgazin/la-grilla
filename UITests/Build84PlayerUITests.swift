import XCTest

/// 84 · The player the tester asked for: a slider to any second and the volume next to the transport, upright and on its side; the same
/// slider and a chip for every part under Claude's draft, which plays on from where it was stopped; and the levels a song gets before
/// Apply (`--levels`), so the draft is as loud as the song it becomes.
final class Build84PlayerUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString,
                               "--screen", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The seconds a slider shows: "0:12 / 1:36" → 12 and 96.
    @MainActor private func seconds(_ slider: XCUIElement) -> (now: Int, total: Int)? {
        let parts = (slider.value as? String ?? "").components(separatedBy: " / ").map { clock -> Int? in
            let values = clock.split(separator: ":").compactMap { Int($0) }
            return values.count == 2 ? values[0] * 60 + values[1] : nil
        }
        guard parts.count == 2, let now = parts[0], let total = parts[1] else { return nil }
        return (now, total)
    }

    /// One field of the runtime trace's first line (`CURRENT | … masterLift=… …`).
    @MainActor private func field(_ key: String, _ app: XCUIApplication) -> String? {
        let line = (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
        return line.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    /// Scrolls the sheet's list until all of `element` is on screen.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 {
            if element.exists, element.isHittable, element.frame.maxY < app.frame.maxY - 40 { return }
            app.swipeUp(velocity: .slow)
        }
    }

    // MARK: The transport

    @MainActor func testTheSongHasASliderAndAVolumeUprightAndOnItsSide() throws {
        let app = launch()
        let transport = app.buttons["perform.transport"]
        XCTAssertTrue(transport.waitForExistence(timeout: 30))
        let slider = app.sliders["transport.scrubber"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10), "The song has a slider")
        let total = try XCTUnwrap(seconds(slider)).total
        XCTAssertGreaterThan(total, 2)
        slider.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? 0) >= total / 4 }, "A stopped song stays where it was put: \(String(describing: slider.value))")

        let volume = app.buttons["transport.volume"]
        XCTAssertTrue(volume.exists)
        volume.tap()
        let level = app.sliders["transport.volume.slider"]
        XCTAssertTrue(level.waitForExistence(timeout: 5), "The volume opens next to the slider")
        level.adjust(toNormalizedSliderPosition: 0.3)
        XCTAssertTrue(eventually { (volume.value as? String ?? "").hasPrefix("-") }, "\(String(describing: volume.value))")
        app.buttons["transport.volume.reset"].tap()
        XCTAssertTrue(eventually { volume.value as? String == "+0.0 dB" }, "Reset is 0 dB, as in the Mixer: \(String(describing: volume.value))")
        shoot("84-volume")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(eventually { !level.exists })

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(eventually { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height && slider.exists && slider.isHittable && volume.isHittable },
                      "On its side the phone has them too")
        shoot("84-slider-landscape")
    }

    // MARK: Claude's draft

    @MainActor func testADraftJumpsBetweenItsPartsPlaysOnAndIsAppliedWithItsLevels() throws {
        // Asked for in words, the song gets a form of its own: several parts to jump between.
        let app = launch("assistant", ["--levels"])
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 30))
        input.tap()
        input.typeText("compose a calm handpan ambient track")
        let ask = app.buttons["assistant.generate"]
        reveal(ask, in: app)
        ask.tap()
        XCTAssertTrue(app.navigationBars["Compose with Claude"].waitForExistence(timeout: 15), "The composer opens with the words")
        let allow = app.buttons["ai.consent.allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let compose = app.buttons["ai.compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        reveal(compose, in: app)
        compose.tap()

        let listen = app.buttons["ai.listen"]
        XCTAssertTrue(app.staticTexts["ai.explanation"].waitForExistence(timeout: 30), "The draft is there")
        reveal(listen, in: app)
        listen.tap()
        // The levels take a few seconds; the button says so and then plays.
        XCTAssertTrue(eventually(60) { listen.label.contains("Stop") }, listen.label)
        let slider = app.sliders["ai.scrubber"]
        reveal(slider, in: app)
        let total = try XCTUnwrap(seconds(slider)).total
        slider.adjust(toNormalizedSliderPosition: 0.6)
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? 0) >= total * 2 / 5 }, "The draft plays on from the slider: \(String(describing: slider.value))")
        XCTAssertTrue(listen.label.contains("Stop"), "It goes on playing")
        shoot("84-draft-slider")
        listen.tap()
        XCTAssertTrue(eventually { !listen.label.contains("Stop") })
        let place = try XCTUnwrap(seconds(slider)).now
        XCTAssertGreaterThanOrEqual(place, total * 2 / 5, "Stopped, the slider stays")
        listen.tap()
        XCTAssertTrue(eventually { listen.label.contains("Stop") && (self.seconds(slider)?.now ?? 0) >= place }, "Listen goes on from there: \(String(describing: slider.value))")
        let first = app.buttons["ai.jump.0"]
        XCTAssertTrue(first.exists && app.buttons["ai.jump.1"].exists, "Every part has its chip")
        first.tap()
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? total) < place }, "A part's chip starts the part: \(String(describing: slider.value))")

        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually(60) { !app.navigationBars["Compose with Claude"].exists }, "Apply closes the composer")
        // Its levels came with it, in the same step: one Undo is enough.
        XCTAssertTrue(eventually { !["none", nil].contains(self.field("masterLift", app)) }, "The song is levelled when it is applied: \(field("masterLift", app) ?? "no trace")")
        shoot("84-levelled-song")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(eventually { !app.buttons["Undo"].firstMatch.isEnabled }, "One Undo takes the song and its levels back")
    }
}
