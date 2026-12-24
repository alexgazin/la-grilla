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
        app.keepLogQuiet(); app.launch()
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

    /// -1 while the progress is not on the screen (asking a missing element for its value ends the test).
    @MainActor private func percent(_ app: XCUIApplication) -> Int {
        let progress = any(app, "stems.progress")
        guard progress.exists, let value = progress.value as? String else { return -1 }
        return Int(value.prefix { $0.isNumber }) ?? -1
    }

    /// "Any song" → the fixture song's check page.
    @MainActor private func chooseFixture(_ app: XCUIApplication) {
        let choose = app.buttons["stems.import"]
        XCTAssertTrue(choose.waitForExistence(timeout: 30), "Any song is open")
        choose.tap()
    }

    /// "Separate" on the check page, once the page is there.
    @MainActor private func start(_ app: XCUIApplication) {
        let start = app.buttons["stems.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the check page offers to separate")
        start.tap()
    }

    /// Separates the fixture song in `mode` and waits for "Open the song".
    @MainActor private func separate(_ app: XCUIApplication, mode: Int = 0) {
        chooseFixture(app)
        let segment = app.buttons["stems.mode.\(mode)"]
        XCTAssertTrue(segment.waitForExistence(timeout: 10))
        segment.tap()
        start(app)
        XCTAssertTrue(any(app, "stems.progress").waitForExistence(timeout: 10), "the progress replaces the check")
        XCTAssertTrue(app.buttons["stems.open-song"].waitForExistence(timeout: 120), "the fixture separation finishes")
        XCTAssertEqual(percent(app), 100)
    }

    @MainActor private func openSong(_ app: XCUIApplication) {
        let open = app.buttons["stems.open-song"]
        open.tap()
        XCTAssertTrue(app.buttons["grid.audio-track.0"].waitForExistence(timeout: 20), "the song opens with its stem tracks")
        XCTAssertTrue(open.waitForNonExistence(timeout: 10), "the sheet leaves the new song")
        // The banner of a new stems song moves the Grid down: what follows looks for its places after that.
        _ = any(app, "stems.welcome").waitForExistence(timeout: 5)
    }

    /// The stems panel, from a stem's label. The audio tracks come last in the Grid and begin under its floating chips and the transport,
    /// where XCTest calls them hittable and the tap opens Backing or moves the song's slider.
    @MainActor private func openPanel(_ app: XCUIApplication, lane: Int = 0, stem: String = "vocals") {
        let label = app.buttons["grid.audio-track.\(lane)"]
        XCTAssertTrue(app.reach(label, in: app.clearStudioBand(), x: 8), "the stem's label comes clear of the Grid's chips")
        label.tap()
        XCTAssertTrue(any(app, "stem-mix.row.\(stem)").waitForExistence(timeout: 10), "a stem's label opens the stems panel")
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
        XCTAssertTrue(app.reach(entry, in: app.sheetBand()), "Projects offers “From a song…”")
        entry.tap()
        separate(app)
        openSong(app)
        for lane in 0..<4 { XCTAssertTrue(app.buttons["grid.audio-track.\(lane)"].exists, "stem lane \(lane)") }
        // 84: the banner of a new stems song comes with the song (it came only after the next edit) and leaves at “Got it”.
        let welcome = any(app, "stems.welcome")
        XCTAssertTrue(welcome.waitForExistence(timeout: 10), "the studio says what the stems are for")
        app.buttons["stems.welcome.dismiss"].tap()
        XCTAssertTrue(welcome.waitForNonExistence(timeout: 10), "“Got it” takes the banner away")
        openPanel(app)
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
        start(app)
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
        start(app)
        XCTAssertTrue(eventually(30) { percent(app) >= 20 }, "a few chunks finish")
        app.buttons["stems.cancel"].tap()
        let confirm = app.buttons["stems.cancel.confirm"].firstMatch   // iOS 26 lists a dialog's button twice, one inside the other
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        // It stops when the chunk on its way is done.
        XCTAssertTrue(app.buttons["stems.resume"].waitForExistence(timeout: 20), "stopped, with Continue")
        let stoppedAt = percent(app)
        XCTAssertGreaterThanOrEqual(stoppedAt, 20, "what is separated stays")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let resume = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'stems.recent.' AND identifier ENDSWITH '.resume'")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), "Recent offers to continue")
        XCTAssertTrue(app.reach(resume, in: app.sheetBand()), "Continue can be reached in Recent")
        resume.tap()
        XCTAssertTrue(any(app, "stems.progress").waitForExistence(timeout: 10))
        // 84: watched until it has gone on past the place it stopped at; the lowest number on the way says where it began.
        var lowest = Int.max
        XCTAssertTrue(eventually(30) {
            let now = percent(app)
            if now >= 0 { lowest = min(lowest, now) }
            return now > stoppedAt
        }, "the separation goes on after \(stoppedAt) percent")
        XCTAssertGreaterThanOrEqual(lowest, stoppedAt, "continues from the same chunk, not from the start")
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
        let blocked = space.buttons["stems.start"]
        XCTAssertTrue(blocked.waitForExistence(timeout: 5))
        XCTAssertFalse(blocked.isEnabled, "nothing starts without room")
        space.terminate()

        let memory = launch("stems", ["--stems-fixture=oom"])
        chooseFixture(memory)
        start(memory)
        XCTAssertTrue(any(memory, "stems.error.memory").waitForExistence(timeout: 60))
        let retry = memory.buttons["stems.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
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
        XCTAssertTrue(apply.waitForNonExistence(timeout: 10), "the part is taken and the check is back")
        start(app)
        let open = app.buttons["stems.open-song"]
        XCTAssertTrue(open.waitForExistence(timeout: 240), "256 bars are separated")
        open.tap()
        // 84: XCTest gives a look 30 s, and every look reads the whole Grid: 256 bars took it 11 to 26 s on an Intel machine. The first one also
        // waited there for the 12 s in which the app makes the Grid, and XCTest gave it up. So it comes later, and it is the only one.
        RunLoop.current.run(until: Date().addingTimeInterval(8 * Host.pace))
        XCTAssertTrue(app.buttons["grid.audio-track.0"].waitForExistence(timeout: 20), "the part opens as a song with its stem tracks")
    }

    @MainActor func testStemMixPresets() {
        let app = separatedSong()
        openPanel(app)
        let preset = app.buttons["stem-mix.preset.no-vocals"], mute = app.buttons["stem-mix.mute.vocals"]
        XCTAssertTrue(preset.waitForExistence(timeout: 10))
        XCTAssertTrue(mute.waitForExistence(timeout: 10))
        preset.tap()
        XCTAssertTrue(eventually { mute.exists && (mute.value as? String) == "On" }, "Mute vocals mutes the vocals stem")
        app.buttons["stem-mix.undo"].tap()
        XCTAssertTrue(eventually { mute.exists && (mute.value as? String) == "Off" }, "one Undo brings it back")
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
        XCTAssertTrue(home.reach(any(home, "export.rights-notice"), in: home.sheetBand()), "audio from an imported recording is said before publishing")
    }

    @MainActor func testVocalsBackingMode() {
        let app = separatedSong(mode: 1)
        XCTAssertTrue(app.buttons["grid.audio-track.1"].exists)
        XCTAssertFalse(app.buttons["grid.audio-track.2"].exists, "Vocals + backing makes two tracks")
        openPanel(app, lane: 1, stem: "backing")
    }

    @MainActor func testStemNotesChords() {
        let app = separatedSong(["--voice-fixture=chords"])
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(undo.isEnabled, "a new song has nothing to undo")
        openPanel(app)
        let notes = app.buttons["stem-mix.notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reach(notes, above: app.buttons["stem-mix.karaoke"]), "“Chords and notes from a stem…” comes clear of the panel's bar")
        notes.tap()
        let other = any(app, "stem-notes.source.other"), run = app.buttons["stem-notes.run"]
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reach(other, above: run), "the other stem comes clear of the button below")
        other.tap()
        run.tap()
        XCTAssertTrue(any(app, "voice.chord.0").waitForExistence(timeout: 30), "59's chord strip reviews the chords")
        XCTAssertTrue(any(app, "stem-notes.from").exists)
        let apply = app.buttons["stem-notes.apply"]
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 10), "the chords go into the song and the sheet closes")
        XCTAssertTrue(eventually { undo.exists && undo.isEnabled }, "the song has changed")
        undo.tap()
        XCTAssertTrue(eventually { undo.exists && !undo.isEnabled }, "applied as one edit: one Undo takes it all back")
    }
}
