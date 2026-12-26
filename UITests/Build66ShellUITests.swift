import XCTest

/// 66 · The iPhone shell against the December 2026 guidelines report: the tabs only navigate (switching them
/// never starts, stops or opens anything, and they stay enabled while the song plays), the loop switch reports
/// its state in portrait and in the landscape column, the Grid's toolbar keeps its labelled tools and the
/// symbol-only More in separate groups, and section headings read in sentence case in English and Russian.
/// Sheets: one with nothing to confirm has a single Close on the leading side; one that edits the song pairs
/// Cancel (leading) with Done (trailing), Cancel puts the song back as the sheet found it and Done keeps it.
final class Build66ShellUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    @MainActor private func launch(language: String = "en") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--project-store-id", UUID().uuidString,
                               "--screen", "grid", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ru" ? "ru_RU" : "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    /// One field of the runtime trace's first line (`CURRENT | … loopEnabled=true|false … actualPlaying=1|0`).
    @MainActor private func field(_ key: String, _ app: XCUIApplication) -> String? {
        let current = (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
        return current.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    @MainActor private func waitForOrientation(_ app: XCUIApplication, landscape: Bool) {
        XCTAssertTrue(eventually(8) {
            let frame = app.windows.firstMatch.frame
            return frame.width > 0 && frame.height > 0 && (frame.width > frame.height) == landscape
        }, "The window did not finish rotating")
    }

    @MainActor func testTabsOnlyNavigateAndStayEnabledWhilePlaying() {
        let app = launch()
        let tabs = app.otherElements["studio.tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "The tab bar is one container")
        XCTAssertEqual(tabs.buttons.count, 3, "Grid, Jam and Mixer, nothing else")
        XCTAssertEqual(field("actualPlaying", app), "0")

        // Switching tabs while stopped plays nothing and opens nothing.
        for tab in ["Jam", "Mixer", "Grid"] {
            let button = tabs.buttons[tab]
            XCTAssertTrue(button.isHittable, "\(tab) is visible")
            button.tap()
            XCTAssertTrue(eventually { button.isSelected }, "\(tab) is the chosen tab")
            XCTAssertTrue(app.buttons["perform.transport"].isHittable, "No sheet covers the studio after \(tab)")
            XCTAssertEqual(field("actualPlaying", app), "0", "\(tab) does not start playback")
        }

        // While the song plays every tab stays enabled, and switching never stops or records.
        app.buttons["Play"].tap()
        XCTAssertTrue(eventually { self.field("actualPlaying", app) == "1" }, "Play starts the song")
        for tab in ["Mixer", "Jam", "Grid"] {
            let button = tabs.buttons[tab]
            XCTAssertTrue(button.isEnabled, "\(tab) stays enabled while playing")
            button.tap()
            XCTAssertTrue(eventually { button.isSelected })
            XCTAssertEqual(field("actualPlaying", app), "1", "\(tab) keeps the song playing")
            XCTAssertTrue(app.buttons["Record drums"].exists, "\(tab) starts no take")
        }
        app.buttons["Stop"].tap()
        XCTAssertTrue(eventually { self.field("actualPlaying", app) == "0" })
    }

    @MainActor func testLoopSwitchReportsItsStateInPortraitAndLandscape() {
        let app = launch()
        let loop = app.buttons["transport.loop"].firstMatch
        XCTAssertTrue(loop.waitForExistence(timeout: 5))
        let initial = loop.value as? String
        XCTAssertTrue(["On", "Off"].contains(initial ?? ""), "The loop switch says whether it is on")
        loop.tap()
        XCTAssertTrue(eventually { (loop.value as? String) != initial }, "A tap flips the loop")
        XCTAssertEqual(field("loopEnabled", app) == "true" ? "On" : "Off", loop.value as? String, "The switch matches the transport")

        // The landscape column has the same switch with the same state.
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForOrientation(app, landscape: true)
        let column = app.buttons["transport.loop"].firstMatch
        XCTAssertTrue(eventually { column.exists && column.isHittable }, "The loop switch is in the landscape column")
        XCTAssertEqual(column.value as? String, field("loopEnabled", app) == "true" ? "On" : "Off")
        column.tap()
        XCTAssertTrue(eventually { (column.value as? String) == initial }, "The column's switch flips the loop back")
        XCTAssertTrue(app.buttons["Grid"].isHittable, "The tabs stay in the column")
    }

    @MainActor func testGridToolbarKeepsLabelledToolsAndMoreInSeparateGroups() {
        let app = launch()
        let labelled = ["backing.open", "harmony.open", "notes.open", "assistant.open"].map { app.buttons[$0].firstMatch }
        let more = app.buttons["tools.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        for button in labelled + [more] {
            XCTAssertTrue(button.isHittable, "\(button.identifier) is on the toolbar")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(button.identifier) keeps a 44 pt target")
            XCTAssertEqual(button.frame.midY, more.frame.midY, accuracy: 6, "One row")
        }
        XCTAssertGreaterThanOrEqual(more.frame.width, 44)
        // The labelled tools sit side by side in one group; More stands a fixed gap away in its own.
        for (left, right) in zip(labelled, labelled.dropFirst()) {
            XCTAssertLessThan(right.frame.minX - left.frame.maxX, 8, "\(left.identifier) and \(right.identifier) share a group")
        }
        let gap = more.frame.minX - labelled[3].frame.maxX
        XCTAssertGreaterThanOrEqual(gap, 8, "More is its own group, not mixed with the labelled tools")
        XCTAssertLessThanOrEqual(more.frame.maxX, app.windows.firstMatch.frame.maxX, "More is on screen")
    }

    @MainActor func testSectionHeadingsReadInSentenceCase() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Arrangement"].waitForExistence(timeout: 5), "The Grid's heading is in sentence case")
        XCTAssertFalse(app.staticTexts["ARRANGEMENT"].exists, "No capitals")
        app.terminate()

        let russian = launch(language: "ru")
        XCTAssertTrue(russian.staticTexts["Аранжировка"].waitForExistence(timeout: 5), "Russian too")
        XCTAssertFalse(russian.staticTexts["АРАНЖИРОВКА"].exists)
        for tab in ["Сетка", "Джем", "Микшер"] {
            XCTAssertTrue(russian.otherElements["studio.tabs"].buttons[tab].exists, "One-word tab label: \(tab)")
        }
    }

    // MARK: Sheets (HIG: one Close, or Cancel with Done)

    /// Opens the Bass sheet from the root bass lane, or from More while the song shows no bass lane.
    @MainActor private func openBass(_ app: XCUIApplication) {
        let lane = app.buttons["bass.open"].firstMatch
        if !(lane.exists && lane.isHittable) { app.buttons["tools.more"].firstMatch.tap() }
        let open = app.buttons["bass.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Bass opens from its lane or from More")
        open.tap()
        XCTAssertTrue(app.switches["bass.enabled"].waitForExistence(timeout: 5), "The Bass sheet is open")
    }

    @MainActor func testSheetWithNothingToConfirmHasOneLeadingClose() {
        let app = launch()
        app.buttons["tools.more"].firstMatch.tap()
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let close = app.sheetClose("settings")
        XCTAssertTrue(close.waitForExistence(timeout: 8), "Settings has a Close")
        XCTAssertEqual(close.label, "Close", "VoiceOver reads the xmark as Close")
        XCTAssertLessThan(close.frame.midX, app.windows.firstMatch.frame.midX, "Close is on the leading side")
        let bar = app.navigationBars["Settings"]
        XCTAssertFalse(bar.buttons["Done"].exists, "No lone Done")
        XCTAssertFalse(bar.buttons["Cancel"].exists, "Nothing to cancel")
        close.tap()
        XCTAssertTrue(eventually { !close.exists }, "Close closes the sheet")
        XCTAssertTrue(app.buttons["perform.transport"].isHittable, "Back in the studio")
    }

    @MainActor func testEditingSheetCancelPutsTheSongBackAndDoneKeepsIt() {
        let app = launch()
        openBass(app)
        let toggle = app.switches["bass.enabled"]
        let initial = toggle.value as? String
        XCTAssertTrue(["0", "1"].contains(initial ?? ""), "The root bass switch reports its state")
        let cancel = app.sheetCancel("bass"), done = app.sheetDone("bass")
        XCTAssertTrue(cancel.exists && done.exists, "Done is paired with Cancel")
        XCTAssertLessThan(cancel.frame.midX, done.frame.midX, "Cancel on the leading side, Done on the trailing side")
        XCTAssertFalse(app.sheetClose("bass").exists, "No Close beside Cancel and Done")

        // Cancel: the change is heard at once, and Cancel puts the song back as the sheet found it.
        toggle.tap()
        XCTAssertTrue(eventually { (toggle.value as? String) != initial }, "The switch changes the song at once")
        cancel.tap()
        XCTAssertTrue(eventually { !toggle.exists }, "Cancel closes the sheet")
        openBass(app)
        XCTAssertEqual(toggle.value as? String, initial, "Cancel put the bass back as the sheet found it")
        app.sheetCancel("bass").tap()
        XCTAssertTrue(eventually { !toggle.exists })

        // One Undo brings back what Cancel took away.
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5) && undo.isEnabled, "Cancel is one undoable step")
        undo.tap()
        openBass(app)
        XCTAssertNotEqual(toggle.value as? String, initial, "Undo brought the sheet's change back")

        // Done keeps a change.
        toggle.tap()
        XCTAssertTrue(eventually { (toggle.value as? String) == initial })
        app.sheetDone("bass").tap()
        XCTAssertTrue(eventually { !toggle.exists }, "Done closes the sheet")
        openBass(app)
        XCTAssertEqual(toggle.value as? String, initial, "Done kept the change")
        app.sheetDone("bass").tap()
    }
}
