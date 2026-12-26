import XCTest

/// 61 · La Grilla on iPad (BUILD61_DESIGN §4.10, group I). These run on the iPad destinations of `ios.yml`
/// ("iPad Pro 13-inch (M4)" and "iPad Air 11-inch (M3)"); on an iPhone they skip, and the iPhone run leaves them out
/// (`scripts/ci/native_scope.py` scopes this class to the iPad job). The shell is chosen by the window's width, so each
/// test sets the orientation it needs and skips where the device cannot give that width (the sheet test needs an
/// 11″ portrait window under 1,000 pt).
final class Build61iPadUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    @MainActor private func launch(_ screen: String?, orientation: UIDeviceOrientation, _ extra: [String] = []) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad layout: runs on the iPad destinations")
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30), "the tablet console is up")
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func windowWidth(_ app: XCUIApplication) -> CGFloat { app.windows.firstMatch.frame.width }

    @MainActor private func firstChord(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    // 1
    /// 13″ landscape (and 11″ landscape, also ≥ 1,000 pt): a chord opens its editor as the inspector column beside
    /// the Grid; the Grid narrows instead of being covered.
    @MainActor func testInspectorColumn() throws {
        let app = try launch("grid", orientation: .landscapeLeft)
        try XCTSkipUnless(windowWidth(app) >= 1_000, "needs a window from 1,000 pt")
        let chord = firstChord(app)
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        chord.tap()
        let inspector = any(app, "ipad.inspector")
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "the chord editor stands as the inspector")
        XCTAssertTrue(any(app, "chord.display-symbol").waitForExistence(timeout: 5), "with the chord editor inside")
        let timeline = any(app, "grid.timeline")
        XCTAssertTrue(timeline.exists)
        XCTAssertTrue(eventually { !timeline.frame.intersects(inspector.frame) }, "the Grid and the panel do not overlap")
        shoot("ipad-grid-inspector")
        // 85: the Grid stays in reach: a tap on another chord brings that one into the column. It kept the first one's symbol, and Apply
        // wrote it over the second.
        let symbol = any(app, "chord.display-symbol"), first = symbol.label
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).element(boundBy: 1)
        let written = second.label
        second.tap()
        XCTAssertTrue(eventually { symbol.exists && symbol.label != first }, "the second chord in the column, not \(first)")
        app.buttons["chord.apply"].firstMatch.tap()
        XCTAssertTrue(eventually { !inspector.exists }, "Apply closes the panel")
        XCTAssertEqual(second.label, written, "and leaves the second chord what it was")
        chord.tap()
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "the editor opens again")
        let close = app.buttons["ipad.inspector.close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(eventually { !inspector.exists }, "Close the panel closes it")
    }

    // 2
    /// 11″ portrait (under 1,000 pt): the same path opens the iPhone's sheet.
    @MainActor func testInspectorSheetOnNarrow() throws {
        let app = try launch("grid", orientation: .portrait)
        let width = windowWidth(app)
        try XCTSkipUnless(width >= 700 && width < 1_000, "needs a regular window under 1,000 pt (11″ portrait)")
        let chord = firstChord(app)
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        chord.tap()
        XCTAssertTrue(any(app, "chord.display-symbol").waitForExistence(timeout: 10), "the chord editor opens")
        XCTAssertFalse(any(app, "ipad.inspector").exists, "as a sheet, not the inspector")
    }

    // 3
    /// Landscape: eight tracks and the master fit without scrolling the strips.
    @MainActor func testMixerAllChannelsVisible() throws {
        let app = try launch("notes-mixer", orientation: .landscapeLeft)
        try XCTSkipUnless(windowWidth(app) >= 1_100, "needs a wide window")
        XCTAssertTrue(app.buttons["mixer.mute.0"].waitForExistence(timeout: 10))
        for index in 0..<8 {
            let mute = app.buttons["mixer.mute.\(index)"]
            XCTAssertTrue(mute.exists && mute.isHittable, "mixer.mute.\(index) is on screen")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(mute.frame), "mixer.mute.\(index) inside the window")
        }
        let master = any(app, "mixer.master-menu")
        XCTAssertTrue(master.exists && master.isHittable, "the master is pinned on the right")
        XCTAssertGreaterThan(master.frame.minX, app.buttons["mixer.mute.7"].frame.maxX, "after the eighth strip")
        shoot("ipad-mixer-all-channels")
    }

    // 4
    /// Wide: the pads stay on the left and the steps show on the right, at the same time.
    @MainActor func testJamTwoColumnsWide() throws {
        let app = try launch("jam", orientation: .landscapeLeft)
        try XCTSkipUnless(windowWidth(app) >= 1_100, "needs a wide window")
        let pad = any(app, "jam.pad.0")
        XCTAssertTrue(pad.waitForExistence(timeout: 10), "the pads")
        let steps = any(app, "jam.lanes").exists ? any(app, "jam.lanes") : any(app, "jam.step.0")
        XCTAssertTrue(steps.waitForExistence(timeout: 10), "and the steps")
        XCTAssertGreaterThan(steps.frame.minX, pad.frame.maxX, "the steps stand to the right of the pads")
        XCTAssertLessThan(abs(steps.frame.minY - pad.frame.minY), pad.frame.height * 4, "side by side, not stacked")
        shoot("ipad-jam-two-columns")
    }

    // 5
    /// The menu bar's keys: Space plays, ⌘2 opens Jam, ⌘1 Grid, ⌘I the inspector.
    @MainActor func testKeyboardShortcuts() throws {
        let app = try launch("grid", orientation: .landscapeLeft)
        try XCTSkipUnless(windowWidth(app) >= 1_000, "the inspector needs a window from 1,000 pt")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(eventually { app.buttons["Stop"].firstMatch.exists }, "Space plays (Play becomes Stop)")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(eventually { app.buttons["Play"].firstMatch.exists }, "and Space stops")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(eventually { app.buttons["Jam"].firstMatch.isSelected }, "⌘2 opens Jam")
        XCTAssertTrue(any(app, "jam.pad.0").waitForExistence(timeout: 10))
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(eventually { app.buttons["Grid"].firstMatch.isSelected }, "⌘1 opens Grid")
        XCTAssertTrue(firstChord(app).waitForExistence(timeout: 10))
        let opened = app.pressOnce("i", .command)
        XCTAssertEqual(opened.ran, 1, "one ⌘I is one command: \(app.commandLog)")
        XCTAssertTrue(any(app, "ipad.inspector").exists, "⌘I opens the inspector, and it stays: \(app.commandLog)")
        let closed = app.pressOnce("i", .command)
        XCTAssertEqual(closed.ran, 1, "one more ⌘I, one more command: \(app.commandLog)")
        XCTAssertTrue(eventually { !self.any(app, "ipad.inspector").exists }, "and closes it: \(app.commandLog)")
        XCTContext.runActivity(named: "KEYREPEAT in use ⌘I held=\(opened.held), \(closed.held) | \(app.commandLog)") { _ in }
    }

    // 6
    /// 11″ and 13″, both orientations: scrolled to the end, the last track clears the console and the hint rail.
    @MainActor func testFloatingBarsDoNotCover() throws {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let app = try launch("notes-mixer", orientation: orientation)
            XCTAssertTrue(app.buttons["mixer.mute.0"].waitForExistence(timeout: 10), "the fixture opens the Mixer")
            app.wakeShortcuts()
            app.typeKey("3", modifierFlags: .command)
            XCTAssertTrue(eventually { app.buttons["Mixer"].firstMatch.isSelected }, "⌘3 opens the Mixer")
            app.typeKey("1", modifierFlags: .command)
            XCTAssertTrue(eventually { app.buttons["Grid"].firstMatch.isSelected }, "⌘1 opens the Grid from the Mixer: \(app.commandLog)")
            let timeline = any(app, "grid.timeline")
            XCTAssertTrue(timeline.waitForExistence(timeout: 10))
            // A finger on the grid itself: on an 11-inch iPad on its side the lower 200 pt belong to the tool rail and the console, whose
            // buttons keep the swipe.
            let area = timeline.frame, floor = app.windows.firstMatch.frame.height * 0.55, home = app.coordinate(withNormalizedOffset: .zero)
            for _ in 0..<6 {
                home.withOffset(CGVector(dx: area.midX, dy: floor))
                    .press(forDuration: 0.05, thenDragTo: home.withOffset(CGVector(dx: area.midX, dy: area.minY + 20)), withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            let lastMute = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.mute.'")).allElementsBoundByIndex.last
            let last = try XCTUnwrap(lastMute, "the last track's switches")
            XCTAssertTrue(eventually { last.isHittable }, "the last track can be tapped")
            let console = app.buttons["perform.transport"].frame
            XCTAssertFalse(last.frame.intersects(console), "the console does not cover the last track")
            for rail in [any(app, "hint.text"), any(app, "quickbar")] where rail.exists {
                XCTAssertFalse(last.frame.intersects(rail.frame), "the hint rail and the quick bar do not cover it")
            }
            app.terminate()
        }
    }

    // 7
    /// The iPad screenshots of design §13: Grid with the inspector, Jam in two columns, the Mixer with every channel,
    /// and the menu bar's overlay while ⌘ is held.
    @MainActor func testCaptureiPadScreens() throws {
        let app = try launch("grid", orientation: .landscapeLeft)
        try XCTSkipUnless(windowWidth(app) >= 1_000, "landscape captures")
        let chord = firstChord(app)
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        chord.tap()
        XCTAssertTrue(any(app, "ipad.inspector").waitForExistence(timeout: 10))
        shoot("ipad-17-grid-inspector")
        app.buttons["ipad.inspector.close"].tap()
        app.wakeShortcuts()
        XCTAssertTrue(any(app, "jam.pad.0").waitForExistence(timeout: 10))
        shoot("ipad-17-jam")
        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(app.buttons["mixer.mute.0"].waitForExistence(timeout: 10))
        shoot("ipad-17-mixer")
        XCUIElement.perform(withKeyModifiers: .command) {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            self.shoot("ipad-17-menu-overlay")
        }
    }
}
