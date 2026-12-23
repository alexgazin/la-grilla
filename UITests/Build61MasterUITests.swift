import XCTest

/// 61 · Mastering 2.0 (BUILD61_DESIGN §5.9, group M). `--master-fixture=<quiet|loud|wide-phase|silent>` measures a
/// fixture song instead of rendering (MasteringFixture); `--sheet master` opens the screen; `--feature-level=simple`
/// is the Simple level. Without these arguments old tests see the classic studio.
final class Build61MasterUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 240 }

    @MainActor private func launch(_ extra: [String], sheet: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (sheet ? ["--sheet", "master"] : []) + extra
        app.launch()
        if sheet { XCTAssertTrue(any(app, "master.target.streaming").waitForExistence(timeout: 30), "Mastering opens") }
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    /// Scrolls the sheet until `element` can be tapped, clear of the floating bottom bar.
    @MainActor private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 { if element.exists && element.isHittable { break }; app.swipeUp() }
        _ = app.reach(element, in: app.sheetBand())
        XCTAssertTrue(element.isHittable, element.identifier)
    }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication) {
        let element = any(app, identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 10), identifier)
        reach(element, in: app)
        element.tap()
    }

    @MainActor private func measure(_ app: XCUIApplication) {
        tap("master.measure", in: app)
        XCTAssertTrue(eventually(15) { self.any(app, "master.result").exists }, "The fixture song is measured")
    }

    // 1
    @MainActor func testTargetsAndMeasure() {
        let app = launch(["--master-fixture=quiet"])
        for target in ["streaming", "appleMusic", "club", "podcast"] { XCTAssertTrue(any(app, "master.target.\(target)").exists, target) }
        XCTAssertTrue((any(app, "master.meter.loudness").value as? String ?? "").contains("Measure"), "Empty meters until measured")
        tap("master.target.podcast", in: app)
        XCTAssertTrue(any(app, "master.target.podcast").isSelected)
        measure(app)
        let loudness = any(app, "master.meter.loudness")
        XCTAssertTrue(eventually { (loudness.value as? String ?? "").contains("LUFS") }, "The loudness meter reads LUFS")
        XCTAssertTrue(any(app, "master.advice.quiet").waitForExistence(timeout: 10), "A quiet song goes up a lot")
        XCTAssertEqual(any(app, "master.measure").label, "Measure again")
        shoot("master-quiet-podcast")
    }

    // 2
    @MainActor func testTooLoudClub() {
        let app = launch(["--master-fixture=loud"])
        measure(app)
        tap("master.target.club", in: app)
        XCTAssertTrue(any(app, "master.advice.too-loud").waitForExistence(timeout: 10), "The club needs more than 6 dB of squeeze")
        tap("master.target.streaming", in: app)
        XCTAssertTrue(eventually { !self.any(app, "master.advice.too-loud").exists }, "Streaming is within reach")
    }

    // 3
    @MainActor func testMonoWarning() {
        let app = launch(["--master-fixture=wide-phase"])
        measure(app)
        // The suggested setting keeps the bass centred; turn it off to hear the problem, on again to fix it.
        let bass = any(app, "master.bass-mono")
        reach(bass, in: app)
        if (bass.value as? String) == "1" { bass.switches.firstMatch.exists ? bass.switches.firstMatch.tap() : bass.tap() }
        XCTAssertTrue(any(app, "master.advice.mono").waitForExistence(timeout: 10), "Part of the sound disappears in mono")
        reach(bass, in: app)
        bass.switches.firstMatch.exists ? bass.switches.firstMatch.tap() : bass.tap()
        XCTAssertTrue(eventually { !self.any(app, "master.advice.mono").exists }, "Bass always centred changes the advice")
    }

    // 4
    @MainActor func testMatchedAB() {
        let app = launch(["--master-fixture=quiet"])
        measure(app)
        let match = any(app, "master.match-loudness")
        reach(match, in: app)
        XCTAssertEqual(match.value as? String, "1", "Compare at equal loudness is on by default")
        tap("master.b", in: app)
        XCTAssertTrue(eventually { self.any(app, "master.b").isSelected }, "B plays")
        XCTAssertTrue(any(app, "master.stop").waitForExistence(timeout: 5))
        tap("master.a", in: app)
        XCTAssertTrue(eventually { self.any(app, "master.a").isSelected }, "A plays")
        tap("master.stop", in: app)
        XCTAssertTrue(eventually { !self.any(app, "master.stop").exists })
    }

    // 5
    @MainActor func testApplyUndo() {
        let app = launch(["--master-fixture=quiet"])
        measure(app)
        let apply = app.buttons["master.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5) && apply.isEnabled)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Master ready"].waitForExistence(timeout: 5) || app.otherElements["Master ready"].exists, "The toast says it")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5) && undo.isEnabled, "Apply is one step of history")
        undo.tap()
        XCTAssertTrue(eventually { !undo.isEnabled }, "One Undo takes the whole master back")
    }

    // 6
    @MainActor func testExportMasterLine() {
        let app = launch(["--sheet", "export"], sheet: false)
        let wav = any(app, "format.wav")
        XCTAssertTrue(wav.waitForExistence(timeout: 30))
        wav.tap()
        let line = any(app, "export.master-line")
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        reach(line, in: app)
        XCTAssertTrue(line.label.contains("Master"), line.label)
        line.tap()
        XCTAssertTrue(any(app, "master.target.streaming").waitForExistence(timeout: 10), "The line opens Mastering")
    }

    // 7
    @MainActor func testSimpleLevel() {
        let app = launch(["--master-fixture=quiet", "--feature-level=simple"])
        XCTAssertTrue(any(app, "master.target.club").exists)
        XCTAssertTrue(any(app, "master.gain").waitForExistence(timeout: 5))
        let a = any(app, "master.a")
        reach(a, in: app)
        XCTAssertTrue(a.exists)
        XCTAssertFalse(any(app, "master.width").exists, "Width waits under Show more")
        tap("master.show-more", in: app)
        XCTAssertTrue(any(app, "master.width").waitForExistence(timeout: 5))
    }
}
