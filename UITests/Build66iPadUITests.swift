import XCTest

/// 66 · La Grilla on iPad after the December 2026 guidelines report: the split view's sidebar of parts and songs, and
/// the Chords menu's number keys. Like `Build61iPadUITests`, these run on the iPad destinations of `ios.yml` ("iPad Pro
/// 13-inch (M4)" and "iPad Air 11-inch (M3)", both in landscape); on an iPhone they skip, and the iPhone run leaves
/// them out (`scripts/ci/native_scope.py` scopes this class to the iPad job). Apple Pencil drawing and pointer hover
/// cannot be driven by XCUITest; their rules are unit-tested in `TabletWorkspaceRulesTests`.
final class Build66iPadUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    @MainActor private func launch(_ screen: String?, _ extra: [String] = []) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad layout: runs on the iPad destinations")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30), "the tablet console is up")
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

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

    @MainActor private func shown(_ element: XCUIElement) -> Bool { element.exists && element.isHittable }

    // 1
    /// The top bar's sidebar button and ⌃⌘S (View › Songs and parts) show and hide the sidebar. It lists the song's
    /// parts and the songs, the current ones selected, and narrows the studio: the bars, the first chord, the
    /// console and the sidebar button itself stay clear of it.
    @MainActor func testSidebarShowsPartsAndSongs() throws {
        let app = try launch("grid")
        app.wakeShortcuts()
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(eventually { app.buttons["Grid"].firstMatch.isSelected }, "⌘1 opens the Grid")
        let toggle = app.buttons["ipad.sidebar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "the top bar has the sidebar button")
        let part = any(app, "ipad.sidebar.part.0")
        XCTAssertFalse(shown(part), "the sidebar starts hidden")

        toggle.tap()
        XCTAssertTrue(eventually { self.shown(part) }, "the sidebar button shows the sidebar")
        XCTAssertTrue(part.isSelected, "with the selected part marked")
        let song = any(app, "ipad.sidebar.song.0")
        XCTAssertTrue(song.waitForExistence(timeout: 10), "and the songs")
        XCTAssertTrue(song.isSelected, "the open song marked")
        XCTAssertTrue(any(app, "ipad.sidebar.all-songs").exists, "with All songs… for Projects")
        let timeline = any(app, "grid.timeline")
        XCTAssertTrue(timeline.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually { timeline.frame.minX >= part.frame.maxX }, "the bars stand beside the sidebar")
        XCTAssertTrue(eventually { self.firstChord(app).isHittable }, "the first chord can still be tapped")
        XCTAssertTrue(app.buttons["perform.transport"].isHittable, "and the console")
        XCTAssertTrue(toggle.isHittable, "and the sidebar button, to hide it again")
        shoot("ipad-66-sidebar")

        XCTAssertEqual(app.pressOnce("s", [.command, .control]).ran, 1, "one ⌃⌘S is one command: \(app.commandLog)")
        XCTAssertTrue(eventually { !self.shown(part) }, "⌃⌘S hides the sidebar: \(app.commandLog)")
        XCTAssertTrue(eventually { self.firstChord(app).isHittable })
        XCTAssertEqual(app.pressOnce("s", [.command, .control]).ran, 1, "one more ⌃⌘S, one more command: \(app.commandLog)")
        XCTAssertTrue(eventually { self.shown(part) }, "and ⌃⌘S shows it: \(app.commandLog)")
        toggle.tap()
        XCTAssertTrue(eventually { !self.shown(part) }, "the sidebar button hides it")
    }

    // 2
    /// Chords › Chord on I…VII: in the Grid the number keys write the key's chords from the bar under the playhead,
    /// and the quick-entry cursor moves on a bar after each one (it moves only when the song changed). The length is
    /// held at one bar for the test (`chord.lastLength`, the quick entry's remembered length).
    @MainActor func testNumberKeysWriteChords() throws {
        let app = try launch("grid", ["-chord.lastLength", "4"])
        XCTAssertTrue(firstChord(app).waitForExistence(timeout: 10), "the Grid is up")
        app.typeKey("5", modifierFlags: [])
        let bar = app.staticTexts["grid.quick.bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "5 opens quick entry and writes V on bar 1")
        XCTAssertTrue(eventually { bar.label == "Bar 2" }, "the cursor moves on to bar 2, so V was written")
        app.typeKey("4", modifierFlags: [])
        XCTAssertTrue(eventually { bar.label == "Bar 3" }, "4 writes IV on bar 2 and moves on")
        shoot("ipad-66-number-keys")
        app.buttons["grid.quick.done"].tap()
        XCTAssertTrue(eventually { !bar.exists }, "Done closes quick entry")
    }

    /// 84: one press runs its command once, also while the studio is busy with what the command opened: the key then counts
    /// as held, and iPadOS repeats a held key's command unless told not to (⌘I opened the inspector and closed it again).
    @MainActor func testOnePressRunsACommandOnce() throws { try pressEachKeyOnce(systemRepeats: false) }

    /// The same while the menu bar is not told: the studio's own hold (`TabletPress`) stands alone.
    @MainActor func testOnePressRunsACommandOnceByTheHoldAlone() throws { try pressEachKeyOnce(systemRepeats: true) }

    /// `--busy-after-command` holds the main thread for 1.5 s after each command. Every press leaves a line in the job log:
    /// `ran` is what the studio did, `held` that something ran the command again.
    @MainActor private func pressEachKeyOnce(systemRepeats: Bool) throws {
        continueAfterFailure = true // the whole table, also after a line that fails
        let app = try launch("grid", ["--busy-after-command"] + (systemRepeats ? ["--system-key-repeat"] : []))
        // Before the shortcuts are registered: the first ⌘1 is lost ("degree1" in the log: only its digit arrived), the second should run.
        for press in 1...2 { report("KEYFIRST press=\(press) \(app.pressOnce("1", .command)) | \(app.commandLog)") }
        app.wakeShortcuts()
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(eventually { app.buttons["Grid"].firstMatch.isSelected }, "⌘1 opens the Grid: \(app.commandLog)")
        for (key, flags, name) in [("i", XCUIElement.KeyModifierFlags.command, "⌘I"), ("s", [.command, .control], "⌃⌘S")] {
            for press in 1...4 {
                let result = app.pressOnce(key, flags)
                let on = name == "⌘I" ? any(app, "ipad.inspector").exists : shown(any(app, "ipad.sidebar.part.0"))
                report("KEYREPEAT system=\(systemRepeats) \(name) press=\(press) ran=\(result.ran) held=\(result.held) on=\(on) | \(app.commandLog)")
                XCTAssertEqual(result.ran, 1, "\(name) \(press) runs once: \(app.commandLog)")
                XCTAssertEqual(on, press % 2 == 1, "\(name) \(press) opens or closes its panel: \(app.commandLog)")
            }
        }
        // The studio does not hold Space back (two quick presses are two commands): what it runs is what the menu bar repeats. Only reported.
        for press in 1...2 {
            let result = app.pressOnce(" ", [])
            report("KEYREPEAT system=\(systemRepeats) Space press=\(press) ran=\(result.ran) held=\(result.held) | \(app.commandLog)")
        }
    }

    /// A measurement in the job log and in the result bundle: XCTest writes the name of every activity to both.
    @MainActor private func report(_ line: String) { XCTContext.runActivity(named: line) { _ in } }

    // 3
    /// The inspector column is not a sheet: it has one close, its own, and the panels inside leave out their sheet's
    /// Cancel and Done (build 66's sheet buttons, `SheetButtons.swift`). The chord editor and the EQ, both iPads in
    /// landscape (from 1,000 pt the panels stand in the column).
    @MainActor func testInspectorColumnHasOneClose() throws {
        let app = try launch("grid")
        XCTAssertGreaterThanOrEqual(app.windows.firstMatch.frame.width, 1_000, "landscape gives the inspector column")
        let chord = firstChord(app)
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        chord.tap()
        let inspector = any(app, "ipad.inspector")
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "the chord editor stands in the column")
        XCTAssertTrue(any(app, "chord.display-symbol").waitForExistence(timeout: 5))
        let close = app.buttons["ipad.inspector.close"]
        XCTAssertTrue(close.isHittable, "with the column's close")
        XCTAssertFalse(inspector.buttons["Cancel"].exists, "and no sheet Cancel")
        close.tap()
        XCTAssertTrue(eventually { !inspector.exists }, "the close closes it")

        app.buttons["Mixer"].firstMatch.tap()
        let eq = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mixer.eq.'")).firstMatch
        XCTAssertTrue(eq.waitForExistence(timeout: 10), "the Mixer's EQ")
        eq.tap()
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "the EQ stands in the column")
        // The column draws no navigation bar of its own (build 82 run: the EQ is there, its bar is not), so look for its content.
        XCTAssertTrue(app.buttons["eq.play"].waitForExistence(timeout: 5), "with the EQ inside")
        XCTAssertTrue(close.isHittable, "with the column's close")
        XCTAssertFalse(app.sheetCancel("eq").exists, "no Cancel: the column's edits apply as made, Undo takes them back")
        XCTAssertFalse(app.sheetDone("eq").exists, "no Done")
        XCTAssertFalse(app.sheetClose("eq").exists, "no second close")
        shoot("ipad-66-inspector-eq")
        close.tap()
        XCTAssertTrue(eventually { !inspector.exists }, "the close closes it")
    }
}
