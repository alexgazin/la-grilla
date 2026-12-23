import XCTest

/// Build 60 · Session players 2.0 and note loops (group R, design §7, §8 and §16).
///
/// Players: the knobs step one detent per increment and undo in one step, a song from before 60
/// reads "as before", room for the vocal needs a voice, and Grid's track menu opens the player.
/// Loops (`--loops-fixture=small`, 12 loops with stable ids): drop at a bar with a toast and one
/// Undo, hold to preview without selecting, an empty search with "Clear filters", the instrument
/// browser's link, and a chord clash with "Fit to your chords".
final class Build60PlayersLoopsUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ extra: [String] = [], screen: String = "grid") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--screen", screen] + extra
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

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Opens an item of the Grid's "More studio tools" menu.
    @MainActor private func tool(_ app: XCUIApplication, _ identifier: String) {
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(identifier) is in the tools menu")
        item.tap()
    }

    /// The backing sheet at full height, on a page (0 Song, 1 Chords, 2 Rhythm, 3 Bass, 4 Texture).
    @MainActor private func openBacking(_ app: XCUIApplication, page: Int) {
        let open = app.buttons["backing.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["backing.page.0"].waitForExistence(timeout: 10), "The backing sheet opens")
        let bar = app.navigationBars["Backing"]
        if bar.waitForExistence(timeout: 3) {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)))
        }
        app.buttons["backing.page.\(page)"].tap()
    }

    @MainActor private func sheetReveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 { if element.exists && element.isHittable { break }; app.swipeUp() }
        app.reach(element, in: app.sheetBand())
    }

    /// Grid › More › Loops…, with the role and tempo filters opened up.
    @MainActor private func openLoops(_ app: XCUIApplication, role: Int? = nil, anyTempo: Bool = true) {
        tool(app, "tools.loops")
        XCTAssertTrue(app.switches["loops.fit"].waitForExistence(timeout: 10) || any(app, "loops.fit").waitForExistence(timeout: 5), "The loops sheet opens")
        if let role { app.buttons["loops.role.\(role)"].tap() }
        if anyTempo {
            let tempo = any(app, "loops.tempo")
            XCTAssertTrue(tempo.waitForExistence(timeout: 5))
            tempo.tap()
            let item = app.buttons["Any"]
            if item.waitForExistence(timeout: 3) { item.tap() }
        }
    }

    // MARK: Players

    @MainActor func testPlayerKnobs() {
        let app = launch()
        openBacking(app, page: 2)
        let knob = any(app, "player.drums.complexity")
        XCTAssertTrue(knob.waitForExistence(timeout: 10), "The drummer's card sits on top of the Rhythm page")
        XCTAssertEqual(knob.value as? String, "as before")
        // 84: five detents over 100 pt of drag. A share of the element's height, which holds the caption too, was 37.9 pt and turned two.
        let middle = knob.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -25)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(eventually { (knob.value as? String) == "4 of 5" }, "One detent up: \(knob.value as? String ?? "")")
        shoot("60-player-drums")
        let undo = app.buttons["backing.undo"]
        sheetReveal(undo, in: app)
        undo.tap()
        XCTAssertTrue(eventually { (knob.value as? String) == "as before" }, "One Undo")
    }

    @MainActor func testLegacyAsBefore() {
        let app = launch()
        openBacking(app, page: 2)
        let knob = any(app, "player.drums.complexity")
        XCTAssertTrue(knob.waitForExistence(timeout: 10))
        XCTAssertEqual(knob.value as? String, "as before", "A song from before 60 has no players: classic")
        XCTAssertTrue(app.buttons["player.drums.fills.1"].isSelected, "Fills: Some, as written")
        XCTAssertFalse(app.switches["player.drums.room"].isEnabled && (app.switches["player.drums.room"].value as? String) == "1")
    }

    @MainActor func testRoomForVocal() {
        var app = launch()
        openBacking(app, page: 3)
        let room = app.switches["player.bass.room"]
        sheetReveal(room, in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        XCTAssertFalse(room.isEnabled, "Nothing to make room for without a voice or a melody")
        app.terminate()
        // 84: the take comes with the audio tracks' screen, which opens over the Grid; with the Grid's own there was none.
        app = launch(["--audio-fixture=take"], screen: "audio-tracks")
        XCTAssertTrue(any(app, "audio.clip.0.0").waitForExistence(timeout: 20), "The take is on its track")
        let close = app.sheetClose("audio")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "The audio tracks close")
        openBacking(app, page: 3)
        let withVoice = app.switches["player.bass.room"]
        sheetReveal(withVoice, in: app)
        XCTAssertTrue(withVoice.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually { withVoice.isEnabled }, "A take on an audio track is a voice to make room for")
    }

    @MainActor func testGridPlayerShortcut() {
        let app = launch()
        let drums = app.buttons["grid.track.drums"]
        XCTAssertTrue(drums.waitForExistence(timeout: 10))
        drums.press(forDuration: 1.0)
        let player = app.buttons["grid.player.drums"]
        XCTAssertTrue(player.waitForExistence(timeout: 5), "Player… is in the track's menu")
        player.tap()
        XCTAssertTrue(any(app, "player.drums.complexity").waitForExistence(timeout: 10), "The backing sheet opens on Rhythm")
        XCTAssertTrue(app.buttons["backing.page.2"].isSelected)
    }

    // MARK: Loops

    @MainActor func testLoopDrop() {
        let app = launch(["--loops-fixture=small", "--notices-stay"])
        openLoops(app, role: 3)
        let row = app.buttons["loops.row.fx.chords.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The fixture's pop chord loop is listed under Chords")
        row.tap()
        let drop = any(app, "loops.add")
        XCTAssertTrue(drop.waitForExistence(timeout: 5), "Drop at bar N appears once a loop is chosen")
        drop.tap()
        XCTAssertTrue(any(app, "loops.toast").waitForExistence(timeout: 10), "The toast names the bars and the track")
        shoot("60-loops-drop")
        app.buttons["loops.close"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        let track = app.buttons.matching(NSPredicate(format: "label == %@", "Studio piano")).firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 5), "A new track named after the loop's instrument")
        undo.tap()
        XCTAssertTrue(eventually { !track.exists }, "One Undo removes it")
    }

    @MainActor func testLoopHold() {
        let app = launch(["--loops-fixture=small"])
        openLoops(app)
        let row = app.buttons["loops.row.fx.beat.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 0.6)
        XCTAssertTrue(eventually { (row.value as? String ?? "").hasPrefix("1 previews") }, "The hold played the loop: \(row.value as? String ?? "")")
        XCTAssertFalse(row.isSelected, "A hold only previews: the row is not chosen")
        XCTAssertFalse(any(app, "loops.add").exists, "Nothing chosen, so no Drop button")
    }

    @MainActor func testLoopSearchEmpty() {
        let app = launch(["--loops-fixture=small"])
        openLoops(app, anyTempo: false)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("zzzz")
        XCTAssertTrue(any(app, "loops.empty").waitForExistence(timeout: 5), "Nothing found")
        let reset = app.buttons["loops.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(eventually { !self.any(app, "loops.empty").exists }, "Clear filters brings the loops back")
    }

    @MainActor func testLoopsFromInstrument() {
        let app = launch(["--loops-fixture=small"])
        app.buttons["Mixer"].tap()
        let sound = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sound.track.harmony.")).firstMatch
        XCTAssertTrue(sound.waitForExistence(timeout: 10)); sound.tap()
        let banks = app.buttons["sound.banks"]
        XCTAssertTrue(banks.waitForExistence(timeout: 10)); banks.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("rhodes")
        let row = app.buttons["sound-bank.row.rhodes"]
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        let link = any(app, "sound-bank.detail.rhodes.loops")
        XCTAssertTrue(link.waitForExistence(timeout: 10), "Loops with this instrument")
        link.tap()
        let loop = app.buttons["loops.add.fx.chords.1"]
        XCTAssertTrue(loop.waitForExistence(timeout: 10), "Only the instrument's loops, at any tempo")
        loop.tap()
        XCTAssertTrue(any(app, "loops.toast").waitForExistence(timeout: 10), "The loop landed")
    }

    @MainActor func testChordsClash() {
        let app = launch(["--loops-fixture=small"])
        openLoops(app, role: 3)
        let row = app.buttons["loops.row.fx.chords.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let clash = any(app, "loops.chords-clash")
        if clash.waitForExistence(timeout: 5) {
            let fit = app.buttons["loops.fit-chords"]
            XCTAssertTrue(fit.waitForExistence(timeout: 5))
            // 84: a chosen loop brings the floating bar (With the song, Drop), and under the picture of the first visit the button lies
            // behind it, where a tap goes to the bar.
            let drop = any(app, "loops.add"), sheet = app.sheetBand()
            let bar = drop.exists ? drop.frame.minY - 4 : sheet.upperBound
            app.reach(fit, in: sheet.lowerBound...max(sheet.lowerBound + 1, min(sheet.upperBound, bar)))
            fit.tap()
            XCTAssertTrue(any(app, "loops.toast").waitForExistence(timeout: 10), "Fitted to your chords and dropped")
        } else {
            // A song without chords there: the loop offers its own chords instead.
            XCTAssertTrue(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Take the loop's chords too")).firstMatch.exists)
        }
    }
}
