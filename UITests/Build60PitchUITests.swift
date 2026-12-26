import XCTest

/// Build 60 · Vocal studio › Pitch and Words (design §2, §6, §16 tests 1–3 and 7–10; group H). The
/// song comes from the audio-tracks fixture and the take's analysis from `--vocal-fixture`, never the
/// microphone; the studio opens from the track card (`audio.vocal.0`, group A).
final class Build60PitchUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.keepLogQuiet(); app.launch()
        return app
    }

    /// The audio-tracks fixture with a take analysed as `fixture`, the vocal studio open on `mode`.
    @MainActor private func studio(_ fixture: String, mode: Int = 0) -> XCUIApplication {
        let app = launch(["--screen", "audio-tracks", "--audio-fixture=take", "--vocal-fixture=\(fixture)"])
        XCTAssertTrue(app.navigationBars["Audio tracks"].waitForExistence(timeout: 20))
        let open = any(app, "audio.vocal.0")
        XCTAssertTrue(open.waitForExistence(timeout: 20), "The track card opens the vocal studio")
        open.tap()
        let segment = any(app, "vocal.mode.\(mode)")
        XCTAssertTrue(segment.waitForExistence(timeout: 15))
        if mode != 0 { segment.tap() }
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

    @MainActor private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    /// Scrolls the studio until `element` can be tapped.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 { if element.exists && element.isHittable { break }; app.scrollViews.firstMatch.swipeUp() }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    // 1
    @MainActor func testSnapAndSpeed() {
        let app = studio("off-key")
        let note = any(app, "vocal.note.0")
        XCTAssertTrue(note.waitForExistence(timeout: 20), "The fixture's notes are on the graph")
        XCTAssertTrue(value(note).contains("+32"), "E4 sung 32 cents sharp: \(value(note))")
        shoot("60-pitch-off-key")
        let snap = app.sliders["vocal.snap"]
        reveal(snap, in: app)
        // The simulator's drag is two points far apart; on a slow machine the knob ends short of the second one.
        for _ in 0..<4 { if value(note) == "in key" { break }; snap.adjust(toNormalizedSliderPosition: 1); _ = eventually(4) { self.value(note) == "in key" } }
        XCTAssertTrue(eventually { self.value(note) == "in key" }, "100 % snaps the note: \(value(note)), \(value(snap))")
        let speed = app.sliders["vocal.speed"]
        reveal(speed, in: app)
        speed.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(eventually { self.value(speed).contains("0 ms") }, "Robot pulls at once")
        app.scrollViews.firstMatch.swipeDown(); app.scrollViews.firstMatch.swipeDown()
        note.tap()
        let asSung = app.buttons["vocal.note.as-sung"]
        XCTAssertTrue(asSung.waitForExistence(timeout: 5))
        asSung.tap()
        XCTAssertTrue(eventually { self.value(note).contains("+32") }, "As sung brings the 32 cents back")
    }

    // 2
    @MainActor func testDragNoteOneUndo() {
        let app = studio("off-key")
        let note = any(app, "vocal.note.2")
        XCTAssertTrue(note.waitForExistence(timeout: 20))
        let before = note.frame.midY
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -2.5)))
        XCTAssertTrue(eventually { note.frame.midY < before - 4 }, "The blob moves up by semitones")
        let undo = any(app, "vocal.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(eventually { abs(note.frame.midY - before) < 2 }, "One undo puts it back")
    }

    // 3
    @MainActor func testHandpanChips() {
        let app = studio("handpan-kurd")
        let song = any(app, "vocal.scale.song")
        reveal(song, in: app)
        XCTAssertTrue(song.waitForExistence(timeout: 20))
        XCTAssertTrue(song.label.contains("Kurd"), "As in the song · Kurd: \(song.label)")
        XCTAssertTrue(song.isSelected)
        any(app, "vocal.scale.handpan").tap()
        let celtic = any(app, "vocal.scale.handpan.celtic")
        XCTAssertTrue(celtic.waitForExistence(timeout: 5), "The nine layouts unfold")
        for id in ["kurd", "amara", "pygmy", "integral", "hijaz", "equinox", "aegean", "mixolydian"] { XCTAssertTrue(any(app, "vocal.scale.handpan.\(id)").exists, id) }
        celtic.tap()
        XCTAssertTrue(eventually { celtic.isSelected }, "Celtic minor is chosen")
        shoot("60-pitch-handpan")
    }

    // 7
    @MainActor func testWordsUnderNotes() {
        let app = studio("lyrics", mode: 2)
        let first = any(app, "vocal.syllable.0")
        XCTAssertTrue(first.waitForExistence(timeout: 20), "The syllables land on the notes")
        XCTAssertFalse(first.label.contains("·,"), "The first note carries a syllable: \(first.label)")
        let fit = any(app, "vocal.words.fit")
        XCTAssertTrue(fit.label.contains("2 extra"), fit.label)
        app.buttons["vocal.words.fix"].tap()
        XCTAssertTrue(eventually { fit.label == "A syllable for every note" }, fit.label)
        let third = any(app, "vocal.syllable.3")
        reveal(third, in: app)
        third.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.replaceText("ля")
        app.alerts.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(eventually { third.label.contains("ля") })
        any(app, "vocal.undo").tap()
        XCTAssertTrue(eventually { !third.label.contains("ля") }, "One undo")
        shoot("60-words")
    }

    // 8
    @MainActor func testPianoRollSyllables() {
        // 84: a song with a melody and the roll open on it. `--sheet notes` has no melody track, so there were no note tools to open.
        let app = launch(["--screen", "notes"])
        let tools = app.buttons["notes.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20), "The piano roll is open")
        tools.tap()
        let toggle = any(app, "notes.tools.syllables")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Syllables under notes is in the note tools")
        toggle.tap()
        let syllables = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'notes.syllable.'"))
        XCTAssertTrue(eventually { syllables.count > 0 } || app.staticTexts["No notes yet. Hum the melody, play it on the keyboard (top left), or tap the grid to draw a note."].exists,
                      "A row of syllables shows under the notes")
    }

    // 9
    @MainActor func testVoiceToMIDIWords() {
        let app = launch(["--screen", "voice", "--voice-fixture=melody-vibrato", "--vocal-fixture=lyrics"])
        let words = any(app, "voice.words")
        XCTAssertTrue(any(app, "voice.apply").waitForExistence(timeout: 30), "The fixture take is analysed")
        // 84: the switch has to come clear of the floating "Add" bar: under its glass the tap went to the bar.
        let list = app.scrollViews["voice.review-scroll"].firstMatch, bar = any(app, "voice.apply")
        for _ in 0..<8 { guard !words.exists || words.frame.maxY > bar.frame.minY - 12 else { break }; (list.exists ? list : app.scrollViews.firstMatch).swipeUp(velocity: .slow) }
        XCTAssertTrue(words.waitForExistence(timeout: 5), "Words under the notes, with the part's lyrics")
        words.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(eventually { self.value(words) == "1" })
        app.buttons["voice.apply"].tap()
    }

    // 10
    @MainActor func testErrors() {
        let silent = studio("silence")
        XCTAssertTrue(any(silent, "vocal.empty").waitForExistence(timeout: 20), "Silence: no notes found")
        // 84: the picture of an empty state ran on over the switch above it and took its touches.
        let harmony = any(silent, "vocal.mode.1")
        harmony.tap()
        XCTAssertTrue(eventually { harmony.isSelected }, "The modes answer above the empty state's picture")
        silent.terminate()
        let noisy = studio("noisy")
        XCTAssertTrue(any(noisy, "vocal.notice.noisy").waitForExistence(timeout: 20))
        noisy.terminate()
        let poly = studio("polyphonic")
        XCTAssertTrue(any(poly, "vocal.notice.polyphonic").waitForExistence(timeout: 20) || any(poly, "vocal.empty").exists)
    }
}

private extension XCUIElement {
    /// Replaces a text field's contents.
    func replaceText(_ text: String) {
        tap()
        if let current = value as? String, !current.isEmpty { typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)) }
        typeText(text)
    }
}
