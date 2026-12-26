import XCTest

/// Build 59 · Voice to MIDI out of beta (design 5, 12): no beta label and honest microcopy, three
/// modes, a melody with vibrato and key candidates, a free take that sets the song tempo with one
/// Undo, "Hear as…", beatbox calibration and the "Beatbox" take, chords with confidence, the live
/// monitor refused on Bluetooth, the error notices, a 118-second take and Claude's tidy-up. Every
/// take is a synthetic fixture (`--voice-fixture`), never the microphone.
final class Build59VoiceUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ extra: [String] = [], language: String = "en") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ru" ? "ru_RU" : "en_US", "--screen", "voice"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.scrollViews["voice.review-scroll"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func fixture(_ name: String, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(["--voice-fixture=\(name)"] + extra)
        XCTAssertTrue(any(app, "voice.apply").waitForExistence(timeout: 30), "The fixture take is analysed")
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

    /// Scrolls until `element` is on screen above the floating bottom bar ("Add …") and below the sheet's own bar: a chip
    /// under that bar's blur still counts as hittable, and a tap at it lands on the bar.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication, up: Bool = true) {
        let scroll = app.scrollViews["voice.review-scroll"]
        func visible() -> Bool {
            guard element.exists, element.isHittable, element.frame.midY > app.sheetBand().lowerBound else { return false }
            let bar = app.buttons["voice.apply"]
            guard bar.exists, bar.identifier != element.identifier else { return true }
            return element.frame.maxY < bar.frame.minY - 4
        }
        for _ in 0..<10 { if visible() { break }; up ? scroll.swipeUp() : scroll.swipeDown() }
    }

    /// "More…" opens group D's browser in pick mode: search it and return a row (`sound-bank.row.<id>`).
    @MainActor private func browserRow(_ app: XCUIApplication, search text: String, id: String? = nil) -> XCUIElement {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "More… pushes the instrument browser")
        field.tap()
        field.typeText(text)
        if let id { return app.buttons["sound-bank.row.\(id)"] }
        return app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND NOT identifier ENDSWITH '.star'")).firstMatch
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The roll's notes (`voice.roll.note.N`) that exist now.
    @MainActor private func rollNotes(_ app: XCUIApplication) -> [XCUIElement] {
        (0..<64).map { any(app, "voice.roll.note.\($0)") }.prefix { $0.exists }.map { $0 }
    }

    // 1
    @MainActor func testNoBetaCapsule() {
        let app = launch()
        XCTAssertTrue(any(app, "voice.accuracy").exists)
        XCTAssertFalse(app.staticTexts["BETA · MONO"].exists)
        XCTAssertFalse(app.staticTexts["БЕТА · МОНО"].exists)
        shoot("59-voice-melody-before")
        app.terminate()
        let russian = launch(language: "ru")
        XCTAssertTrue(any(russian, "voice.accuracy").exists)
        XCTAssertFalse(russian.staticTexts["БЕТА · МОНО"].exists)
        XCTAssertFalse(russian.staticTexts["BETA · MONO"].exists)
    }

    // 2
    @MainActor func testModes() {
        let app = launch()
        let record = app.buttons["voice.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        XCTAssertEqual(record.label, "Record melody")
        app.buttons["voice.mode.1"].tap()
        XCTAssertTrue(eventually { record.label == "Record beat" })
        XCTAssertTrue(any(app, "voice.accuracy").label.contains("kick"))
        XCTAssertTrue(any(app, "voice.beatbox.calibrate").exists)
        app.buttons["voice.mode.2"].tap()
        XCTAssertTrue(eventually { record.label == "Record chords" })
        XCTAssertTrue(any(app, "voice.accuracy").label.contains("guitar"))
        app.buttons["voice.mode.0"].tap()
        XCTAssertTrue(eventually { record.label == "Record melody" })
    }

    // 3
    @MainActor func testMelodyExpression() {
        let app = fixture("melody-vibrato")
        let count = app.staticTexts["voice.note-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertNotNil(count.label.range(of: #"^\d+ notes$"#, options: .regularExpression), count.label)
        XCTAssertTrue(any(app, "voice.uncertain-count").exists)
        XCTAssertTrue(rollNotes(app).contains { ($0.value as? String)?.contains("vibrato") == true }, "A sung vibrato is on a note")
        shoot("59-voice-melody-result")
        let flat = app.buttons["voice.snap.expression.2"]
        reveal(flat, in: app)
        flat.tap()
        XCTAssertTrue(eventually { !self.rollNotes(app).contains { ($0.value as? String)?.contains("vibrato") == true } }, "Flat removes it")
        let key = any(app, "voice.key")
        reveal(key, in: app, up: false)
        key.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'most likely'")).firstMatch.waitForExistence(timeout: 5))
    }

    // 4
    @MainActor func testFreeTakeTempo() {
        let app = fixture("melody-free")
        let tempo = any(app, "voice.tempo")
        XCTAssertTrue(tempo.waitForExistence(timeout: 10))
        let before = app.staticTexts["voice.fixture-bpm"].label
        XCTAssertTrue(tempo.label.hasPrefix("≈"), tempo.label)
        tempo.tap()
        let use = app.buttons["voice.tempo.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()
        XCTAssertTrue(eventually { app.staticTexts["voice.fixture-bpm"].label == "96" })
        XCTAssertTrue(eventually { tempo.label.contains("96 BPM") })
        app.buttons["Cancel"].tap()
        let studioTempo = app.staticTexts["studio.tempo"]
        XCTAssertTrue(studioTempo.waitForExistence(timeout: 10))
        XCTAssertEqual(studioTempo.label, "96 BPM")
        app.buttons["Undo"].tap()
        XCTAssertTrue(eventually { studioTempo.label == before + " BPM" }, "One Undo brings the song tempo back")
    }

    // 5
    @MainActor func testHearAs() {
        let app = fixture("melody-vibrato")
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'voice.hear-as.' AND NOT identifier IN {'voice.hear-as.more', 'voice.hear-as.keep'}"))
        let preview = app.staticTexts["voice.fixture-preview"]
        if chips.count > 0 {
            let chip = chips.firstMatch
            reveal(chip, in: app)
            chip.tap()
            XCTAssertTrue(eventually { preview.label == "PREVIEW" }, "A chip plays the melody on that instrument")
            app.buttons["voice.play"].tap()
        }
        let more = app.buttons["voice.hear-as.more"]
        reveal(more, in: app)
        more.tap()
        let row = browserRow(app, search: "guitar")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = row.identifier.replacingOccurrences(of: "sound-bank.row.", with: "")
        row.tap()
        app.buttons["sound-bank.apply"].tap()
        let picked = app.buttons["voice.hear-as.\(id)"]
        XCTAssertTrue(picked.waitForExistence(timeout: 5))
        XCTAssertTrue(picked.isSelected)
        XCTAssertTrue(eventually { preview.label == "PREVIEW" })
        XCTAssertTrue(app.switches["voice.hear-as.keep"].exists)
    }

    // 6
    @MainActor func testBeatboxCalibrationAndApply() {
        let app = fixture("beatbox-calibration")
        let calibrate = app.buttons["voice.beatbox.calibrate"]
        reveal(calibrate, in: app, up: false)
        calibrate.tap()
        XCTAssertTrue(any(app, "voice.beatbox.calibration").waitForExistence(timeout: 10))
        for step in 0..<3 {
            let field = any(app, "voice.beatbox.step.\(step)")
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            XCTAssertTrue(eventually(15) { (field.value as? String)?.hasSuffix("3 of 3") == true }, "Step \(step) fills its three dots")
        }
        shoot("59-voice-beatbox-calibration")
        let done = app.buttons["voice.beatbox.done"]
        XCTAssertTrue(eventually { done.isEnabled })
        done.tap()
        XCTAssertTrue(any(app, "voice.beatbox.lanes").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["voice.hit-count"].label.hasPrefix("16 hits"), app.staticTexts["voice.hit-count"].label)
        app.buttons["voice.apply"].tap()
        XCTAssertTrue(eventually { !app.scrollViews["voice.review-scroll"].exists }, "The beat lands and the sheet closes")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
    }

    // 7
    @MainActor func testChordsConfidence() {
        let app = fixture("chords")
        let first = any(app, "voice.chord.0")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(first.label, "Am")
        XCTAssertTrue((first.value as? String)?.contains("%") == true)
        XCTAssertTrue(app.staticTexts["voice.chord-count"].label.hasPrefix("4 chords"))
        shoot("59-voice-chords")
        first.tap()
        let alternative = app.buttons["voice.chord.0.alt.1"]
        XCTAssertTrue(alternative.waitForExistence(timeout: 5))
        alternative.tap()
        XCTAssertTrue(eventually { first.label != "Am" }, "The runner-up replaces the chord")
        app.buttons["voice.apply"].tap()
        XCTAssertTrue(eventually { !app.scrollViews["voice.review-scroll"].exists })
    }

    // 8
    @MainActor func testLiveMonitorBluetooth() {
        let app = launch(["--route-fixture=bluetooth"])
        let toggle = app.switches["voice.live-monitor"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertTrue(app.staticTexts["voice.live-monitor.hint"].exists)
        shoot("59-voice-live-bluetooth")
    }

    // 9
    @MainActor func testErrors() {
        var app = launch(["--voice-fixture=silence"])
        XCTAssertTrue(any(app, "voice.notice.nothing").waitForExistence(timeout: 30))
        XCTAssertTrue(any(app, "voice.retry").exists)
        shoot("59-voice-nothing")
        app.terminate()
        app = fixture("noisy")
        XCTAssertTrue(any(app, "voice.notice.noisy").waitForExistence(timeout: 10))
        app.terminate()
        app = fixture("out-of-range")
        let more = app.buttons["voice.hear-as.more"]
        reveal(more, in: app)
        more.tap()
        // The light acoustic guitar starts at E2: the low notes are out of its range.
        let guitar = browserRow(app, search: "guitar", id: "steel-guitar")
        XCTAssertTrue(guitar.waitForExistence(timeout: 5))
        guitar.tap()
        app.buttons["sound-bank.apply"].tap()
        let octave = app.buttons["voice.range.octave-up"]
        reveal(octave, in: app)
        XCTAssertTrue(octave.waitForExistence(timeout: 5))
        octave.tap()
        XCTAssertTrue(eventually { !app.buttons["voice.range.octave-up"].exists })
    }

    // 10
    @MainActor func testLongTake() {
        let app = fixture("long-118s")
        let place = any(app, "voice.where")
        reveal(place, in: app, up: false)
        XCTAssertTrue(place.label.contains("120 s"), place.label)
        XCTAssertTrue(app.staticTexts["voice.note-count"].waitForExistence(timeout: 10))
        app.buttons["voice.apply"].tap()
        XCTAssertTrue(eventually(20) { !app.scrollViews["voice.review-scroll"].exists }, "A 118 s take passes Project.validate")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
    }

    // 11
    @MainActor func testClaudeTidy() {
        var app = fixture("melody-vibrato", ["--claude-stub"])
        let tidy = app.buttons["voice.claude.tidy"]
        reveal(tidy, in: app)
        XCTAssertTrue(tidy.isEnabled)
        let count = app.staticTexts["voice.note-count"].label
        tidy.tap()
        let after = app.buttons["voice.claude.b"]
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        after.tap()
        XCTAssertTrue(app.buttons["voice.claude.stop"].waitForExistence(timeout: 5))
        let keep = app.buttons["voice.claude.keep"]
        reveal(keep, in: app)
        keep.tap()
        XCTAssertTrue(eventually { app.staticTexts["voice.note-count"].label != count }, "Claude's version is kept")
        app.terminate()
        app = fixture("melody-vibrato")
        let locked = app.buttons["voice.claude.tidy"]
        reveal(locked, in: app)
        XCTAssertFalse(locked.isEnabled, "Without Claude the button waits for a key")
    }

    // 12 · What's New of the final build (61): Claude first, then any song in four stems; Try it opens the stems home.
    @MainActor func testWhatsNewTryItOpensVoice() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--screen", "grid", "--whats-new"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["whatsnew.close"].waitForExistence(timeout: 30), "What's New opens")
        XCTAssertTrue(app.staticTexts["Any song, four stems"].exists)
        XCTAssertTrue(app.buttons["whatsnew.try.0"].exists, "Claude keeps Try it")
        XCTAssertFalse(app.buttons["whatsnew.try.5"].exists, "Whole song has no Try it here")
        let tryStems = app.buttons["whatsnew.try.1"]
        XCTAssertTrue(tryStems.exists, "The stems item has Try it")
        for _ in 0..<6 { if tryStems.isHittable { break }; app.swipeUp() }
        shoot("61-whats-new")
        tryStems.tap()
        XCTAssertTrue(app.buttons["stems.close"].waitForExistence(timeout: 10), "Try it opens the stems home")
    }
}
