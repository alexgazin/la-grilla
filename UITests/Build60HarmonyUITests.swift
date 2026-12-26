import XCTest

/// Build 60 · Vocal studio › Harmony (design §3, §16 tests 4–6; group H): a harmony voice from the
/// song's chords as editable notes, the scale when there are none, and the double. The take and its
/// analysis are fixtures (`--screen audio-tracks`, `--vocal-fixture`).
final class Build60HarmonyUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func studio(_ fixture: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--screen", "audio-tracks", "--audio-fixture=take", "--vocal-fixture=\(fixture)"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.navigationBars["Audio tracks"].waitForExistence(timeout: 20))
        let open = any(app, "audio.vocal.0")
        XCTAssertTrue(open.waitForExistence(timeout: 20), "The track card opens the vocal studio")
        open.tap()
        let harmony = any(app, "vocal.mode.1")
        XCTAssertTrue(harmony.waitForExistence(timeout: 15))
        harmony.tap()
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 { if element.exists && element.isHittable { break }; app.scrollViews.firstMatch.swipeUp() }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    // 4
    @MainActor func testHarmonyFromChords() {
        let app = studio("off-key")
        let third = any(app, "vocal.harmony.add.third-up")
        reveal(third, in: app)
        XCTAssertTrue(third.waitForExistence(timeout: 20))
        XCTAssertFalse(any(app, "vocal.harmony.scale-notice").exists, "The demo has chords")
        third.tap()
        let row = any(app, "vocal.harmony.row.0")
        reveal(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "A harmony voice appears")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Harmony 1'")).firstMatch.exists)
        XCTAssertTrue(any(app, "vocal.harmony.note.0").exists, "Its notes are amber blobs on the graph")
        shoot("60-harmony-row")
        let notes = any(app, "vocal.harmony.notes.0")
        reveal(notes, in: app)
        notes.tap()
        let first = any(app, "harmony.notes.row.0")
        XCTAssertTrue(first.waitForExistence(timeout: 10), "Notes › lists the voice's notes")
        XCTAssertTrue(app.staticTexts["Plays in your voice"].exists)
        // iOS 26 puts the stepper's own identifier in front of its buttons' names.
        first.buttons["harmony.notes.row.0-Increment"].firstMatch.tap()
        XCTAssertTrue(eventually { first.label.contains("edited") || first.staticTexts.containing(NSPredicate(format: "label CONTAINS 'edited'")).count > 0 })
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let undo = any(app, "vocal.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        undo.tap()
        XCTAssertTrue(eventually { !any(app, "vocal.harmony.row.0").exists }, "Undo takes the voice away")
    }

    // 5
    @MainActor func testHarmonyWithoutChords() {
        let app = studio("no-chords")
        let notice = any(app, "vocal.harmony.scale-notice")
        reveal(notice, in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: 20), "No chords: harmonies follow the scale")
        let fifth = any(app, "vocal.harmony.add.fifth")
        reveal(fifth, in: app)
        XCTAssertTrue(fifth.isEnabled)
        fifth.tap()
        XCTAssertTrue(any(app, "vocal.harmony.row.0").waitForExistence(timeout: 10))
    }

    // 6
    @MainActor func testDoubling() {
        let app = studio("off-key")
        let amount = app.sliders["vocal.double.amount"]
        reveal(amount, in: app)
        XCTAssertTrue(amount.waitForExistence(timeout: 20))
        amount.adjust(toNormalizedSliderPosition: 0.5)
        // XCTest's adjustment is a best effort (26% and 50% were both seen): some way up, and the value says so.
        XCTAssertTrue(eventually { (10...90).contains(Int((amount.value as? String ?? "").filter(\.isNumber)) ?? 0) }, "The amount shows: \(amount.value ?? "")")
        let second = any(app, "vocal.double.kind.1")
        reveal(second, in: app)
        XCTAssertFalse(second.isEnabled, "One take: no second take to double with")
        XCTAssertTrue(app.staticTexts["These bars need a second take: record them in a loop."].exists)
        shoot("60-doubling")
    }
}
