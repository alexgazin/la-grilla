import XCTest

/// 61 · Stems (BUILD61_DESIGN §1.15, group T). `--stems-fixture` replaces the separation with the fixture engine and a
/// synthetic song (`ready`, `slow`, `protected`, `too-short`, `no-space`, `oom`, `long-300-bars`, …); `--stems-model`
/// fakes the model pack's state. The design's `long-140-bars` now fits in 256 bars, so the range test uses 300 bars.
final class Build61StemsUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ sheet: String?, _ extra: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (sheet.map { ["--sheet", $0] } ?? []) + extra
        app.launch()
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

    /// Scrolls the open sheet until `element` can be tapped.
    @MainActor private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.identifier)
    }

    @MainActor private func percent(_ app: XCUIApplication) -> Int {
        let value = any(app, "stems.progress").value as? String ?? ""
        return Int(value.prefix { $0.isNumber }) ?? -1
    }

    /// "Any song" → the fixture song's check page.
    @MainActor private func chooseFixture(_ app: XCUIApplication) {
        let choose = app.buttons["stems.import"]
        XCTAssertTrue(choose.waitForExistence(timeout: 30), "Any song is open")
        choose.tap()
    }

    /// Separates the fixture song in `mode` and waits for "Open the song".
    @MainActor private func separate(_ app: XCUIApplication, mode: Int = 0) {
        chooseFixture(app)
        let segment = app.buttons["stems.mode.\(mode)"]
        XCTAssertTrue(segment.waitForExistence(timeout: 10))
        segment.tap()
        let start = app.buttons["stems.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(any(app, "stems.progress").waitForExistence(timeout: 10), "the progress replaces the check")
        XCTAssertTrue(app.buttons["stems.open-song"].waitForExistence(timeout: 120), "the fixture separation finishes")
        XCTAssertEqual(percent(app), 100)
    }

    @MainActor private func openSong(_ app: XCUIApplication) {
        app.buttons["stems.open-song"].tap()
        XCTAssertTrue(app.buttons["grid.audio-track.0"].waitForExistence(timeout: 20), "the song opens with its stem tracks")
    }

    @MainActor private func separatedSong(_ extra: [String] = [], mode: Int = 0) -> XCUIApplication {
        let app = launch("stems", ["--stems-fixture=ready", "--stems-model=installed"] + extra)
        separate(app, mode: mode)
        openSong(app)
        return app
    }

    @MainActor func testImportSeparateOpen() {
        let app = launch("projects", ["--stems-fixture=ready", "--stems-model=installed"])
        let entry = app.buttons["project.from-song"]
        XCTAssertTrue(entry.waitForExistence(timeout: 30))
        reach(entry, in: app)
        entry.tap()
        separate(app)
        openSong(app)
        for lane in 0..<4 { XCTAssertTrue(app.buttons["grid.audio-track.\(lane)"].exists, "stem lane \(lane)") }
        app.buttons["grid.audio-track.0"].tap()
        XCTAssertTrue(any(app, "stem-mix.row.vocals").waitForExistence(timeout: 10), "a stem's label opens the stems panel")
    }

    @MainActor func testModelDownloadThenSeparate() {
        let app = launch("stems", ["--stems-model=none", "--pack-source=fixture"])
        XCTAssertTrue(any(app, "stems.model-card").waitForExistence(timeout: 30), "the model card shows both sizes while the model is missing")
        chooseFixture(app)
        let start = app.buttons["stems.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(start.label.hasPrefix("Download model and separate"), start.label)
        start.tap()
        XCTAssertTrue(app.buttons["stems.open-song"].waitForExistence(timeout: 120), "separation starts on its own once the model is there")
    }

    @MainActor func testMinimizeAndNotice() {
        let app = launch("stems", ["--stems-fixture=slow"])
        chooseFixture(app)
        app.buttons["stems.start"].tap()
        let minimize = app.buttons["stems.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 10))
        minimize.tap()
        XCTAssertTrue(any(app, "studio.stems-progress").waitForExistence(timeout: 10), "the studio shows the separation")
        app.buttons["studio.stems-progress.open"].tap()
        XCTAssertTrue(any(app, "stems.progress").waitForExistence(timeout: 10), "Open brings the progress back")
    }

    @MainActor func testCancelAndResume() {
        let app = launch("stems", ["--stems-fixture=slow"])
        chooseFixture(app)
        app.buttons["stems.start"].tap()
        XCTAssertTrue(eventually(30) { percent(app) >= 20 }, "a few chunks finish")
        app.buttons["stems.cancel"].tap()
        let confirm = app.buttons["stems.cancel.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["stems.resume"].waitForExistence(timeout: 15), "stopped, with Continue")
        let stoppedAt = percent(app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let resume = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'stems.recent.' AND identifier ENDSWITH '.resume'")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), "Recent offers to continue")
        resume.tap()
        XCTAssertTrue(any(app, "stems.progress").waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(percent(app), stoppedAt, "continues from the same chunk, not from the start")
    }

    @MainActor func testErrors() {
        let protected = launch("stems", ["--stems-fixture=protected"])
        chooseFixture(protected)
        XCTAssertTrue(any(protected, "stems.error.protected").waitForExistence(timeout: 10))
        protected.terminate()

        let short = launch("stems", ["--stems-fixture=too-short"])
        chooseFixture(short)
        XCTAssertTrue(any(short, "stems.error.short").waitForExistence(timeout: 10))
        short.terminate()

        let space = launch("stems", ["--stems-fixture=no-space"])
        chooseFixture(space)
        XCTAssertTrue(any(space, "stems.error.space").waitForExistence(timeout: 10))
        XCTAssertFalse(space.buttons["stems.start"].isEnabled, "nothing starts without room")
        space.terminate()

        let memory = launch("stems", ["--stems-fixture=oom"])
        chooseFixture(memory)
        memory.buttons["stems.start"].tap()
        XCTAssertTrue(any(memory, "stems.error.memory").waitForExistence(timeout: 60))
        memory.buttons["stems.retry"].tap()
        XCTAssertTrue(memory.buttons["stems.open-song"].waitForExistence(timeout: 120), "smaller chunks finish")
    }

    @MainActor func testLongSongRange() {
        let app = launch("stems", ["--stems-fixture=long-300-bars"])
        chooseFixture(app)
        let range = app.buttons["stems.range"]
        XCTAssertTrue(range.waitForExistence(timeout: 10), "a song longer than 256 bars offers a part")
        range.tap()
        let apply = app.buttons["stems.range.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        apply.tap()
        app.buttons["stems.start"].tap()
        XCTAssertTrue(app.buttons["stems.open-song"].waitForExistence(timeout: 240))
        openSong(app)
    }

    @MainActor func testStemMixPresets() {
        let app = separatedSong()
        app.buttons["grid.audio-track.0"].tap()
        let preset = app.buttons["stem-mix.preset.no-vocals"]
        XCTAssertTrue(preset.waitForExistence(timeout: 10))
        preset.tap()
        let mute = app.buttons["stem-mix.mute.vocals"]
        XCTAssertTrue(eventually { (mute.value as? String) == "On" }, "Mute vocals mutes the vocals stem")
        app.buttons["stem-mix.undo"].tap()
        XCTAssertTrue(eventually { (mute.value as? String) == "Off" }, "one Undo brings it back")
    }

    @MainActor func testRightsNotices() {
        let home = launch("stems", ["--stems-fixture=ready", "--stems-model=installed"])
        XCTAssertTrue(any(home, "stems.rights").waitForExistence(timeout: 30), "the rights line is under the import")
        separate(home)
        openSong(home)
        let export = home.buttons["export.open"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        // 84: the project copy comes first. The formats stand in a lazy grid at the top, and once the sheet is scrolled to the notice under
        // the audio settings the grid is gone.
        let copy = home.buttons["format.project"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        copy.tap()
        let include = any(home, "export.include-stems")
        XCTAssertTrue(include.waitForExistence(timeout: 5), "a project copy leaves stems out unless switched on")
        home.buttons["format.wav"].tap()
        XCTAssertTrue(eventually { !include.exists }, "the switch belongs to the project copy")
        let notice = any(home, "export.rights-notice")
        reach(notice, in: home)
        XCTAssertTrue(notice.exists, "audio from an imported recording is said before publishing")
    }

    @MainActor func testVocalsBackingMode() {
        let app = separatedSong(mode: 1)
        XCTAssertTrue(app.buttons["grid.audio-track.1"].exists)
        XCTAssertFalse(app.buttons["grid.audio-track.2"].exists, "Vocals + backing makes two tracks")
        app.buttons["grid.audio-track.1"].tap()
        XCTAssertTrue(any(app, "stem-mix.row.backing").waitForExistence(timeout: 10))
    }

    @MainActor func testStemNotesChords() {
        let app = separatedSong(["--voice-fixture=chords"])
        app.buttons["grid.audio-track.0"].tap()
        let notes = app.buttons["stem-mix.notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        reach(notes, in: app)
        notes.tap()
        let other = any(app, "stem-notes.source.other")
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()
        app.buttons["stem-notes.run"].tap()
        XCTAssertTrue(any(app, "voice.chord.0").waitForExistence(timeout: 30), "59's chord strip reviews the chords")
        XCTAssertTrue(any(app, "stem-notes.from").exists)
        app.buttons["stem-notes.apply"].tap()
        XCTAssertTrue(eventually { !any(app, "stem-notes.apply").exists }, "applied as one edit")
    }
}
