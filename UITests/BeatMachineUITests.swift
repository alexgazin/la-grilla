import XCTest

/// Beat machine: a ready beat is chosen, edited, heard with the song and put in with one Undo.
final class BeatMachineUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor func testReadyBeatIsEditedHeardAndPutInWithOneUndo() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", "jam", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["studio.tempo"].label, "120 BPM")
        let entry = app.buttons["jam.beat-machine"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        // 58-LG: the entry sits under the floating console (solid over Jam), where XCTest still calls
        // it hittable and its tap lands on the transport. Drag it up in the pads' margin first.
        XCTAssertTrue(app.reach(entry, in: app.studioBand(), x: 8), "The beat machine entry clear of the console")
        entry.tap()
        XCTAssertTrue(app.navigationBars["Beat machine"].waitForExistence(timeout: 8))

        let preset = app.buttons["beat.preset.trap-dark"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        preset.tap()
        XCTAssertEqual(app.staticTexts["beat.bpm"].label, "145")
        XCTAssertEqual(app.staticTexts["beat.title"].label, "Dark Trap")

        // A kick on the third sixteenth: the step reports its new state.
        let step = app.buttons["beat.step.0.2"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        // Bring the row up first: a tap sent while XCTest is still scrolling only stops the scroll.
        let window = app.windows.firstMatch.frame
        // Drag in the page's side margin: a slow drag that starts on a ready-beat card is a hold
        // that plays it (U67), not a scroll.
        let margin = app.windows.firstMatch
        for _ in 0..<6 {
            let frame = step.frame
            if step.isHittable, frame.minY > window.minY + 120, frame.maxY < window.maxY * 0.7 { break }
            let up = frame.minY > window.minY + 120
            margin.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: up ? 0.7 : 0.35))
                .press(forDuration: 0.05, thenDragTo: margin.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: up ? 0.45 : 0.6)))
        }
        XCTAssertTrue(step.isHittable)
        XCTAssertEqual(step.value as? String, "Off")
        step.tap()
        let hit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Hit'"), object: step)
        if XCTWaiter.wait(for: [hit], timeout: 3) != .completed { print(app.debugDescription) }
        XCTAssertEqual(step.value as? String, "Hit")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "BeatMachine-pattern"; shot.lifetime = .keepAlways; add(shot)

        let play = app.buttons["beat.play"]
        for _ in 0..<8 { if play.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(play.waitForExistence(timeout: 5) && play.isEnabled, "The kit and the 808 are ready")
        // 58-LG: the sheet's rows run on to the bottom edge; a tap in the home-indicator strip is lost.
        // The drags run in the side margin, where no ready-beat card answers a press.
        let apply = app.buttons["beat.apply"]
        XCTAssertTrue(app.reach(apply, in: app.sheetBand(), x: 6) && app.reach(play, in: app.sheetBand(), x: 6))
        play.tap()
        XCTAssertEqual(play.label, "Stop")
        XCTAssertEqual(app.staticTexts["studio.tempo"].label, "120 BPM", "Listening changes nothing")
        let panel = XCTAttachment(screenshot: app.screenshot()); panel.name = "BeatMachine-apply"; panel.lifetime = .keepAlways; add(panel)

        XCTAssertTrue(app.reach(apply, in: app.sheetBand(), x: 6), "Put the beat in stays clear of the bottom edge")
        apply.tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.navigationBars["Beat machine"])
        wait(for: [closed], timeout: 15 * Host.pace)
        XCTAssertEqual(app.staticTexts["studio.tempo"].label, "145 BPM")
        app.buttons["Undo"].tap()
        XCTAssertEqual(app.staticTexts["studio.tempo"].label, "120 BPM", "One Undo takes the whole beat back")
    }
}
