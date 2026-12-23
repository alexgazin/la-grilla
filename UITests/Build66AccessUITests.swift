import XCTest

/// 66 · J: accessibility of the grid and the editors (design guidelines, December 2026). What VoiceOver
/// reads is checked through labels and values; the custom actions and rotors are covered by the
/// domain tests of the rules they call (XCTest cannot invoke a custom action or a rotor).
final class Build66AccessUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", screen,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return condition()
    }

    // MARK: Grid

    /// The song table: a Song row ("Bar 2, Verse, Am, …") and one row per track, bars as columns.
    @MainActor func testSongTableHasTrackRowsAndBarColumns() {
        let app = launch("grid", ["--voiceover-table"])
        let bar = app.buttons["grid.table.row.2"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        XCTAssertTrue(bar.label.hasPrefix("Bar 2,") && bar.label.contains("Am"), bar.label)
        XCTAssertTrue(bar.label.contains("drums"), "The bar says which parts play: \(bar.label)")
        let drums = app.buttons["grid.table.1.1"]
        XCTAssertTrue(drums.exists, "The drum track is a row with a cell per bar")
        XCTAssertTrue(drums.label.hasPrefix("Bar 1, Drums: "), drums.label)
        XCTAssertTrue(app.buttons["grid.table.0.2"].label.contains("Am"), app.buttons["grid.table.0.2"].label)
    }

    /// A chord tile says the chord first, then its degree, bar and section, and what plays with it.
    @MainActor func testChordTileReadsChordDegreeAndBar() {
        let app = launch("grid")
        let chords = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'"))
        XCTAssertTrue(chords.firstMatch.waitForExistence(timeout: 10))
        let first = chords.element(boundBy: 0)
        XCTAssertTrue(first.label.hasPrefix("C, "), first.label)
        let value = first.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix("degree 1, Bar 1,"), value)
        let second = chords.element(boundBy: 1)
        XCTAssertTrue((second.value as? String ?? "").hasPrefix("degree 6, Bar 2,"), second.value as? String ?? "")
    }

    // MARK: Piano roll

    @MainActor private func openNoteRoll() -> XCUIApplication {
        let app = launch("grid")
        XCTAssertTrue(app.buttons["notes.open"].waitForExistence(timeout: 15))
        app.buttons["notes.open"].tap()
        XCTAssertTrue(app.navigationBars["Piano roll"].waitForExistence(timeout: 5))
        app.buttons["notes.add"].tap()
        return app
    }

    @MainActor private func chooseFold(_ app: XCUIApplication, _ id: String, _ title: String) {
        app.buttons["notes.fold"].tap()
        let item = any(app, "notes.fold.\(id)")
        let option = item.waitForExistence(timeout: 3) ? item : app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 3), "The \(title) rows option")
        option.tap()
    }

    @MainActor private func operation(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let button = app.buttons["notes.op.\(id)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        // The operations scroll after the note buttons: bring them in.
        for _ in 0..<3 { if button.isHittable { break }; app.buttons["notes.add"].swipeLeft() }
        XCTAssertTrue(button.isHittable, "notes.op.\(id) can be tapped")
        return button
    }

    /// «Все / Лад / Используемые» fold the rows; the selected note is moved, transposed and taken an
    /// octave up with buttons; each button is one undoable edit.
    @MainActor func testPianoRollFoldsRowsAndEditsTheNoteWithButtons() {
        let app = openNoteRoll()
        defer { app.terminate() }
        let pitch = app.steppers["notes.selection.pitch"], start = app.steppers["notes.selection.start"]
        XCTAssertEqual(pitch.value as? String, "C5")
        let keys = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Preview '"))
        XCTAssertEqual(keys.count, 24, "All: two octaves of keys")
        operation(app, "octaveUp").tap()
        XCTAssertTrue(eventually { pitch.value as? String == "C6" }, pitch.value as? String ?? "")
        operation(app, "later").tap()
        XCTAssertTrue(eventually { start.value as? String == "1:1:240" }, start.value as? String ?? "")
        operation(app, "down").tap()
        XCTAssertTrue(eventually { pitch.value as? String == "B5" }, "All: down a semitone")
        chooseFold(app, "scale", "Scale")
        XCTAssertTrue(eventually { keys.count == 14 }, "Scale: the seven tones of C major in two octaves, \(keys.count)")
        XCTAssertEqual(app.buttons["notes.op.up"].label, "Up a step of the key")
        operation(app, "up").tap()
        XCTAssertTrue(eventually { pitch.value as? String == "C6" }, "Scale: up a step of the key")
        chooseFold(app, "inUse", "In use")
        XCTAssertTrue(eventually { keys.count == 1 }, "In use: only the pitch the part plays, \(keys.count)")
        app.buttons["notes.undo"].tap()
        XCTAssertTrue(eventually { pitch.value as? String == "B5" }, "One Undo per button")
        chooseFold(app, "all", "All")
        XCTAssertTrue(eventually { keys.count == 24 })
    }

    /// Paste says (and draws) where the copy will land before it is pasted.
    @MainActor func testPasteSaysWhereTheNoteLands() {
        let app = openNoteRoll()
        defer { app.terminate() }
        app.buttons["Copy note"].tap()
        let paste = app.buttons["Paste note"]
        XCTAssertEqual(paste.value as? String, "C5 at 1:1:480", "Right after the selected note")
        paste.tap()
        XCTAssertEqual(app.staticTexts["notes.count"].label, "2")
        XCTAssertEqual(app.steppers["notes.selection.start"].value as? String, "1:1:480", "The copy is selected where the preview said")
    }

    // MARK: Step sequencer

    @MainActor private func openSteps(_ app: XCUIApplication) {
        let steps = app.buttons["Steps"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reach(steps, in: app.studioBand(), x: 8))
        steps.tap()
    }

    @MainActor private func mode(_ app: XCUIApplication, _ title: String) {
        let picker = app.segmentedControls["jam.step-mode"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(app.reach(picker, in: app.studioBand(), x: 8))
        picker.buttons[title].tap()
    }

    @MainActor private func step(_ app: XCUIApplication, _ index: Int) -> XCUIElement {
        let step = app.buttons["jam.step.\(index)"].firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        XCTAssertTrue(app.reach(step, in: app.studioBand(), x: 8), "jam.step.\(index) clear of the floating bars")
        return step
    }

    /// Labelled modes: editing a step's velocity, chance or repeats lights it, and the value is spoken in full.
    @MainActor func testStepModesEditValuesAndLightTheStep() {
        let app = launch("jam")
        openSteps(app)
        mode(app, "Velocity")
        var current = step(app, 1)
        XCTAssertEqual(current.value as? String, "Off")
        current.tap()
        XCTAssertTrue(eventually { current.value as? String == "On, velocity 100" }, current.value as? String ?? "")
        current.tap()
        XCTAssertTrue(eventually { current.value as? String == "On, velocity 127" }, current.value as? String ?? "")
        mode(app, "Chance")
        current = step(app, 2)
        current.tap()
        XCTAssertTrue(eventually { current.value as? String == "On, chance 75%" }, current.value as? String ?? "")
        mode(app, "Repeats")
        current = step(app, 3)
        current.tap()
        XCTAssertTrue(eventually { current.value as? String == "On, 2 times" }, current.value as? String ?? "")
        mode(app, "On/Off")
        current = step(app, 3)
        XCTAssertEqual(current.value as? String, "On")
        current.tap()
        XCTAssertTrue(eventually { current.value as? String == "Off" }, "On/Off still toggles")
        XCTAssertTrue(app.buttons["Undo"].firstMatch.isEnabled)
    }

    /// Durations are named in full: "1/8 triplet", not "1/8T".
    @MainActor func testStepSizeNamesTripletsInFull() {
        let app = launch("jam")
        openSteps(app)
        let size = app.buttons["jam.step-division"]
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertTrue(app.reach(size, in: app.studioBand(), x: 8))
        size.tap()
        XCTAssertTrue(app.buttons["1/8 triplet"].firstMatch.waitForExistence(timeout: 3), "The menu names the triplet in full")
        XCTAssertTrue(app.buttons["1/16 triplet"].firstMatch.exists)
        app.buttons["1/16"].firstMatch.tap()
        XCTAssertEqual(size.value as? String, "1/16")
    }

    // MARK: Beat machine and mixer

    @MainActor func testBeatStepsSayTheirPadAndStep() {
        let app = launch("jam")
        let entry = app.buttons["jam.beat-machine"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(app.reach(entry, in: app.studioBand(), x: 8))
        entry.tap()
        XCTAssertTrue(app.navigationBars["Beat machine"].waitForExistence(timeout: 8))
        let step = app.buttons["beat.step.0.2"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        XCTAssertTrue(step.label.hasSuffix(", step 3"), step.label)
        XCTAssertTrue(app.buttons["beat.pad.0"].exists, "The pads stay buttons with direct touch")
    }

    @MainActor func testPanKnobSaysLeftCentreRight() {
        let app = launch("mixer")
        let pan = app.sliders["mixer.pan.0"]
        XCTAssertTrue(pan.waitForExistence(timeout: 10))
        XCTAssertEqual(pan.value as? String, "centre", "Pan is spoken, not read as the code C")
    }
}
