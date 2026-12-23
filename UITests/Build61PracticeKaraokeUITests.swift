import XCTest

/// 61 · Practice 2.0 and karaoke (BUILD61_DESIGN §1.8, §1.9, §1.15): the loop and the speed through the studio transport
/// (the song's tempo never changes), "I'm playing" as a runtime mute, practice of a file without separating, karaoke
/// without lyrics, lyrics fitted to the vocal stem, chords from a stem, and karaoke's line change under Reduce Motion.
/// Stems come from the fixtures (`--stems-fixture`, `--stems-model=installed`); a practised file comes from
/// `--practice-file-fixture` (a tone written to a temporary file in place of the document picker).
final class Build61PracticeKaraokeUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", "grid",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// A control that stands still: on a bar, or on a page that does not scroll. (84: every one of them was looked for with twelve swipes
    /// over the first scroll view, which under an open sheet is the studio's.)
    @MainActor private func tap(_ app: XCUIApplication, _ identifier: String, timeout: TimeInterval = 10) {
        let element = any(app, identifier)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(identifier) exists")
        element.tap()
    }

    /// A row of an open sheet, brought clear above `bar`, the button that floats at the sheet's lower edge.
    @MainActor private func tap(_ app: XCUIApplication, _ identifier: String, above bar: String) {
        let element = any(app, identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(identifier) exists")
        XCTAssertTrue(app.reach(element, above: any(app, bar)), "\(identifier) comes clear of \(bar)")
        element.tap()
    }

    @MainActor private func chosen(_ app: XCUIApplication, _ identifier: String) -> Bool {
        let element = any(app, identifier)
        return element.exists && element.isSelected
    }

    @MainActor private func command(_ text: String, in app: XCUIApplication) {
        app.buttons["commands.open"].tap()
        let field = app.textFields["commands.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text + "\n")
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// "Any song" with the fixture stems (design §1.15 test 1), up to the new song in the studio.
    @MainActor private func openStemSong(_ app: XCUIApplication) {
        app.buttons["Projects"].tap()
        let entry = any(app, "project.from-song")
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Projects is open")
        XCTAssertTrue(app.reach(entry, in: app.sheetBand()), "Projects offers “From a song…”")
        entry.tap()
        // 84: “Any song” opens first; the check with the result and Separate comes after its “Choose a song”.
        tap(app, "stems.import")
        tap(app, "stems.mode.0")
        tap(app, "stems.start")
        let open = any(app, "stems.open-song")
        XCTAssertTrue(open.waitForExistence(timeout: 120), "the fixture separation finishes")
        open.tap()
        XCTAssertTrue(any(app, "grid.audio-track.0").waitForExistence(timeout: 15), "the stems are audio tracks")
        XCTAssertTrue(open.waitForNonExistence(timeout: 10), "the sheet leaves the new song")
        // The banner of a new stems song moves the Grid down: what follows looks for its places after that.
        _ = any(app, "stems.welcome").waitForExistence(timeout: 5)
    }

    /// The stems panel from the vocal stem's label, which begins under the Grid's floating chips.
    @MainActor private func openStemsPanel(_ app: XCUIApplication) {
        let label = any(app, "grid.audio-track.0")
        XCTAssertTrue(app.reach(label, in: app.clearStudioBand(), x: 8), "the stem's label comes clear of the Grid's chips")
        label.tap()
        XCTAssertTrue(any(app, "stem-mix.row.vocals").waitForExistence(timeout: 10), "the label opens the stems panel")
    }

    // MARK: 1 · Loop and speed

    @MainActor func testPracticeLoopAndSpeed() {
        // 84: a song of sixteen bars. The `ready` song has six, and a loop is never longer than its song.
        let app = launch(["--stems-fixture=long-16-bars", "--stems-model=installed"])
        openStemSong(app)
        let tempo = any(app, "studio.tempo").label
        openStemsPanel(app)
        tap(app, "stem-mix.practice")
        XCTAssertTrue(app.navigationBars["Practice"].waitForExistence(timeout: 10))
        let loop = any(app, "practice.loop.label"), speed = any(app, "practice.speed"), play = app.buttons["practice.play"]
        tap(app, "practice.loop.8", above: "practice.play")
        XCTAssertTrue(eventually(5) { loop.exists && loop.label.contains("8 bars") }, "the loop label says 8 bars: \(loop.label)")
        tap(app, "practice.speed.70", above: "practice.play")
        XCTAssertTrue(eventually(5) { speed.exists && (speed.value as? String)?.contains("70") == true }, "the speed is 70 %")
        shoot("61-practice-loop-speed")
        tap(app, "practice.play")
        XCTAssertTrue(eventually(5) { play.exists && play.label.contains("Stop") }, "the loop plays")
        tap(app, "practice.play")
        tap(app, "practice.close")
        XCTAssertTrue(any(app, "studio.tempo").waitForExistence(timeout: 10))
        XCTAssertEqual(any(app, "studio.tempo").label, tempo, "practice never changes the song's tempo")
    }

    // MARK: 2 · "I'm playing" mutes only during practice

    @MainActor func testMineMute() {
        let app = launch(["--stems-fixture=ready", "--stems-model=installed"])
        openStemSong(app)
        openStemsPanel(app)
        let bass = any(app, "stem-mix.mute.bass")
        XCTAssertTrue(bass.waitForExistence(timeout: 10))
        XCTAssertEqual(bass.value as? String, "Off")
        tap(app, "stem-mix.practice")
        XCTAssertTrue(app.navigationBars["Practice"].waitForExistence(timeout: 10))
        tap(app, "practice.mine.bass", above: "practice.play")
        XCTAssertTrue(eventually(5) { chosen(app, "practice.mine.bass") }, "the bass chip is chosen")
        // 84: Off is chosen from the start, so Quiet comes before it.
        tap(app, "practice.mine-level.1", above: "practice.play")
        XCTAssertTrue(eventually(5) { chosen(app, "practice.mine-level.1") }, "the bass is quiet while practising")
        tap(app, "practice.mine-level.0", above: "practice.play")
        XCTAssertTrue(eventually(5) { chosen(app, "practice.mine-level.0") }, "the bass is off while practising")
        tap(app, "practice.close")
        XCTAssertTrue(app.navigationBars["Practice"].waitForNonExistence(timeout: 10))
        openStemsPanel(app)
        XCTAssertTrue(bass.waitForExistence(timeout: 10))
        XCTAssertEqual(bass.value as? String, "Off", "practice muted a copy: after Close the song's bass is as it was")
    }

    // MARK: 3 · A file without separating

    @MainActor func testPracticeWithoutStems() {
        let app = launch(["--practice-file-fixture"])
        command("Work out a song", in: app)
        XCTAssertTrue(app.navigationBars["Practice"].waitForExistence(timeout: 10))
        tap(app, "practice.load", above: "practice.play")
        XCTAssertTrue(any(app, "practice.separate").waitForExistence(timeout: 10), "a file not separated offers “Separate ›”")
        XCTAssertTrue(any(app, "practice.separate.notice").exists, "the “I'm playing” block is a notice")
        XCTAssertFalse(any(app, "practice.mine.none").exists, "no parts to mute without stems")
        XCTAssertTrue(any(app, "practice.source").label.contains("not separated"))
        shoot("61-practice-file")
        let play = app.buttons["practice.play"], error = any(app, "practice.error")
        tap(app, "practice.play")
        XCTAssertTrue(eventually(5) { play.exists && play.label.contains("Stop") }, "the file plays: \(error.exists ? error.label : "no error shown")")
        XCTAssertFalse(error.exists, "nothing went wrong on the way")
        tap(app, "practice.play")
        tap(app, "practice.close")
    }

    // MARK: 4 · Karaoke without lyrics

    @MainActor func testKaraokeEmptyLyrics() {
        let app = launch()
        command("Karaoke", in: app)
        XCTAssertTrue(any(app, "karaoke.empty").waitForExistence(timeout: 10), "a song without lyrics shows the empty state")
        shoot("61-karaoke-empty")
        tap(app, "karaoke.add-lyrics")
        XCTAssertTrue(app.navigationBars["Lyrics"].waitForExistence(timeout: 10) || any(app, "lyrics.text").waitForExistence(timeout: 5), "“Add lyrics” opens the lyrics")
    }

    // MARK: 5 · Lyrics fitted to the vocal stem

    @MainActor func testKaraokeAlign() {
        let app = launch(["--stems-fixture=vocals-lyrics", "--stems-model=installed"])
        openStemSong(app)
        openStemsPanel(app)
        tap(app, "stem-mix.karaoke")
        tap(app, "karaoke.align", timeout: 15)
        let aligned = any(app, "karaoke.aligned")
        XCTAssertTrue(aligned.waitForExistence(timeout: 30), "the lines are fitted to the vocal stem")
        XCTAssertTrue(aligned.label.contains("syllables"), aligned.label)
        tap(app, "karaoke.voice.0")
        XCTAssertTrue(eventually(5) { chosen(app, "karaoke.voice.0") }, "“Off” mutes the vocals")
        shoot("61-karaoke-aligned")
        tap(app, "karaoke.play")
        XCTAssertTrue(any(app, "karaoke.line").waitForExistence(timeout: 5))
        tap(app, "karaoke.play")
        tap(app, "karaoke.close")
    }

    // MARK: 6 · Chords from a stem

    @MainActor func testStemNotesChords() {
        let app = launch(["--stems-fixture=ready", "--stems-model=installed", "--voice-fixture=chords"])
        openStemSong(app)
        // 84: the header's Undo is always there; what it can take back says whether the chords were one edit.
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(undo.isEnabled, "a new song has nothing to undo")
        openStemsPanel(app)
        tap(app, "stem-mix.notes", above: "stem-mix.karaoke")
        tap(app, "stem-notes.source.other", above: "stem-notes.run")
        tap(app, "stem-notes.run")
        XCTAssertTrue(any(app, "voice.chord.0").waitForExistence(timeout: 30), "a chord strip from the other stem")
        tap(app, "stem-notes.apply")
        XCTAssertTrue(any(app, "stem-notes.apply").waitForNonExistence(timeout: 10), "the chords go into the song and the sheet closes")
        XCTAssertTrue(eventually { undo.exists && undo.isEnabled }, "the song has changed")
        undo.tap()
        XCTAssertTrue(eventually { undo.exists && !undo.isEnabled }, "the chords are one edit: one Undo takes them all back")
    }

    // MARK: 7 · Karaoke under Reduce Motion

    @MainActor func testKaraokeReduceMotion() {
        let app = launch(["--stems-fixture=vocals-lyrics", "--stems-model=installed", "--reduce-motion"])
        openStemSong(app)
        openStemsPanel(app)
        tap(app, "stem-mix.karaoke")
        tap(app, "karaoke.align", timeout: 15)
        XCTAssertTrue(any(app, "karaoke.aligned").waitForExistence(timeout: 30))
        let line = any(app, "karaoke.line")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        let before = line.label
        var changed = false
        for _ in 0..<6 {
            if changed { break }
            tap(app, "karaoke.forward")
            // Without motion the new line is there in the very next frame: no cross-fade with the old text.
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            changed = line.label != before && !line.label.isEmpty
        }
        XCTAssertTrue(changed, "the line changes at once under Reduce Motion")
        tap(app, "karaoke.close")
    }
}
