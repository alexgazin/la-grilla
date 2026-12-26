import XCTest

/// Build 56: mute and solo on the Grid's track headers, a backing built from ready tables
/// (rhythm, bass, texture, chords by bars), calmer and denser parts, one hint at a time under
/// the lanes, composing with AI (a canned answer, never the network) and quick export.
final class Build56UITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String? = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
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

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The song length in the arrangement header ("4 bars").
    @MainActor private func songBars(_ app: XCUIApplication) -> String {
        let header = app.staticTexts["grid.zoom-diagnostics"]
        return header.exists ? header.label : ""
    }

    /// Only asked while no sheet is open (the backing table also shows "N bars" per part).
    @MainActor private func hasBars(_ bars: Int, in app: XCUIApplication) -> Bool {
        songBars(app) == "\(bars) bars" || app.staticTexts["\(bars) bars"].exists
    }

    @MainActor private func sectionCount(_ app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.section.'")).count
    }

    /// A hint chip's trigger kind ("repeat-bar", "move"…), or nil while no chip shows.
    @MainActor private func hintKind(_ app: XCUIApplication) -> String? {
        let chip = any(app, "hint.chip")
        return chip.exists ? chip.value as? String : nil
    }

    @MainActor private func undo(_ app: XCUIApplication) {
        let button = app.buttons["Undo"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { button.isEnabled }, "Something to undo")
        button.tap()
    }

    /// The first word of a chord button's label: "Am, VI" → "Am".
    @MainActor private func symbol(of element: XCUIElement) -> String {
        String(element.label.split(whereSeparator: { $0 == "," || $0 == " " }).first ?? "")
    }

    /// Opens the backing sheet from the Grid's tools; `expand` pulls it up to full height by its
    /// navigation bar (not by scrolling, which would move the content).
    @MainActor private func openBacking(_ app: XCUIApplication, expand: Bool = true) {
        let open = app.buttons["backing.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["backing.page.0"].waitForExistence(timeout: 10), "The backing sheet opens")
        guard expand else { return }
        let bar = app.navigationBars["Backing"]
        if bar.waitForExistence(timeout: 3) {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)))
        }
    }

    @MainActor private func closeBacking(_ app: XCUIApplication) {
        let done = app.buttons["backing.close"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(eventually { !app.buttons["backing.page.0"].exists }, "The backing sheet closes")
    }

    /// Scrolls the open backing sheet until `element` can be tapped: up for rows below the fold
    /// (lazy rows appear as they come near), down for controls scrolled off the top.
    @MainActor private func sheetReveal(_ element: XCUIElement, in app: XCUIApplication) {
        let page = app.scrollViews.containing(.button, identifier: "backing.page.0").firstMatch
        for _ in 0..<12 {
            if element.exists && element.isHittable { break }
            guard page.exists else { app.swipeUp(); continue }
            let above = element.exists && element.frame.maxY < page.frame.minY + 20
            if above { page.swipeDown() } else { page.swipeUp() }
        }
        // 58-LG: the sheet's rows run on to the bottom edge, where XCTest still calls a row hittable
        // but its tap in the home-indicator strip is lost (the Handpan Pulse row at y 951).
        app.reach(element, in: app.sheetBand())
    }

    /// The part of the timeline on screen: the horizontal lanes clipped by the vertical page that
    /// scrolls them (lanes below the page's edge are not visible, whatever their frame says).
    @MainActor private func visibleTimeline(_ app: XCUIApplication) -> CGRect {
        let timeline = app.scrollViews["grid.timeline"]
        guard timeline.exists else { return .null }
        var visible = timeline.frame.intersection(app.windows.firstMatch.frame)
        let pages = app.scrollViews.containing(.scrollView, identifier: "grid.timeline")
        var clipped = false
        for index in 0..<pages.count {
            let page = pages.element(boundBy: index)
            if page.exists, page.identifier != "grid.timeline" { visible = visible.intersection(page.frame); clipped = true }
        }
        if !clipped, app.scrollViews.firstMatch.identifier != "grid.timeline" { visible = visible.intersection(app.scrollViews.firstMatch.frame) }
        return visible
    }

    // MARK: 3 · Lanes with mute and solo

    @MainActor func testTrackHeadersMuteAndSoloAndUndoBringsTheMixBack() {
        let app = launch()
        let muteDrums = app.buttons["grid.mute.1"], soloChords = app.buttons["grid.solo.0"]
        XCTAssertTrue(muteDrums.waitForExistence(timeout: 10), "M and S sit on the track headers")
        for id in ["grid.mute.0", "grid.solo.0", "grid.solo.1", "grid.mute.2", "grid.solo.2"] { XCTAssertTrue(app.buttons[id].exists, id) }
        XCTAssertEqual(muteDrums.value as? String, "Off")
        XCTAssertEqual(soloChords.value as? String, "Off")
        muteDrums.tap()
        XCTAssertTrue(eventually { muteDrums.value as? String == "On" }, "The drums are muted")
        shoot("56-mute-drums")
        undo(app)
        XCTAssertTrue(eventually { muteDrums.value as? String == "Off" }, "Undo unmutes the drums")
        soloChords.tap()
        XCTAssertTrue(eventually { soloChords.value as? String == "On" }, "The chords play alone")
        undo(app)
        XCTAssertTrue(eventually { soloChords.value as? String == "Off" }, "Undo ends the solo")
        // 4 · The same horizontal lanes, with M and S, in landscape.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(eventually { app.buttons["grid.mute.1"].exists && app.scrollViews["grid.timeline"].exists }, "Landscape keeps the lanes and their switches")
        shoot("56-landscape-lanes")
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: 1 · Rhythm, bass and texture from ready tables

    @MainActor func testBackingTablesPickARhythmBassAndTextureForThePart() {
        let app = launch()
        openBacking(app)
        app.buttons["backing.page.2"].tap()                     // Rhythm
        let acoustic = app.buttons["backing.genre.acoustic"]
        XCTAssertTrue(acoustic.waitForExistence(timeout: 5), "Acoustic & handpan is a style of the rhythm table")
        acoustic.tap()
        XCTAssertTrue(eventually { acoustic.isSelected })
        // The demo song is at 120 BPM; the handpan beats are slower, so drop the tempo filter.
        let fits = app.buttons["backing.fits"]
        if fits.isSelected { fits.tap() }
        XCTAssertTrue(eventually { !fits.isSelected })
        let pulse = app.buttons["backing.rhythm.acoustic-handpan-pulse"]
        sheetReveal(pulse, in: app)
        XCTAssertTrue(pulse.exists && pulse.isHittable, "The handpan pulse is in the table")
        XCTAssertFalse(app.buttons["backing.rhythm.house-909"].exists, "Other styles are filtered out")
        pulse.tap()
        XCTAssertTrue(eventually(10) { pulse.isSelected }, "The beat goes on the part and is marked")
        shoot("56-backing-rhythm")
        closeBacking(app)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.isEnabled, "Placing the beat is one Undo")

        openBacking(app)
        let rhythmCard = app.buttons["backing.card.0.rhythm"]
        sheetReveal(rhythmCard, in: app)
        XCTAssertTrue(rhythmCard.label.contains("Handpan Pulse"), "The song table names the part's beat: \(rhythmCard.label)")

        let bassPage = app.buttons["backing.page.3"]
        sheetReveal(bassPage, in: app)
        bassPage.tap()
        let ostinato = app.buttons["backing.bass.ostinato"]
        sheetReveal(ostinato, in: app)
        XCTAssertTrue(ostinato.exists, "The low ostinato is a bass template")
        ostinato.tap()
        XCTAssertTrue(eventually { ostinato.isSelected }, "The bass follows the chords as an ostinato")
        XCTAssertFalse(app.buttons["backing.bass.held"].isSelected)

        let texturePage = app.buttons["backing.page.4"]
        sheetReveal(texturePage, in: app)
        texturePage.tap()
        let handpan = app.buttons["backing.texture.handpan"]
        sheetReveal(handpan, in: app)
        XCTAssertTrue(handpan.exists, "The handpan ripple is a chord texture")
        handpan.tap()
        XCTAssertTrue(eventually { handpan.isSelected }, "The chords play as a handpan ripple")
        shoot("56-backing-texture")

        let songPage = app.buttons["backing.page.0"]
        sheetReveal(songPage, in: app)
        songPage.tap()
        let bassCard = app.buttons["backing.card.0.bass"], textureCard = app.buttons["backing.card.0.texture"]
        sheetReveal(textureCard, in: app)
        XCTAssertTrue(bassCard.label.contains("Low ostinato"), bassCard.label)
        XCTAssertTrue(textureCard.label.contains("Handpan ripple"), textureCard.label)
        shoot("56-backing-song-table")
    }

    // MARK: 2 · Chords by bars

    @MainActor func testChordsByBarsFillThePartAndTheCursorMovesOn() {
        let app = launch()
        openBacking(app)
        let chordsPage = app.buttons["backing.page.1"]
        chordsPage.tap()
        XCTAssertTrue(eventually { chordsPage.isSelected })
        let cursor = app.staticTexts["backing.cursor"]
        sheetReveal(cursor, in: app)
        XCTAssertTrue(cursor.waitForExistence(timeout: 5))
        XCTAssertTrue(cursor.label.contains("bar 1, beat 1"), cursor.label)

        let twoBars = app.buttons["backing.length.2"]
        sheetReveal(twoBars, in: app)
        twoBars.tap()
        XCTAssertTrue(eventually { twoBars.isSelected })
        let home = app.buttons["backing.chord.0"]
        sheetReveal(home, in: app)
        let homeSymbol = symbol(of: home)
        home.tap()
        let first = app.buttons["backing.slot.0"]
        XCTAssertTrue(eventually { first.exists && first.label.hasPrefix(homeSymbol) && first.label.contains("2") }, "A 2-bar chord fills bars 1–2: \(first.exists ? first.label : "no slot")")
        XCTAssertTrue(eventually { cursor.label.contains("bar 3, beat 1") }, "The next chord goes to bar 3: \(cursor.label)")

        let oneBar = app.buttons["backing.length.1"]
        sheetReveal(oneBar, in: app)
        oneBar.tap()
        XCTAssertTrue(eventually { oneBar.isSelected })
        let sixth = app.buttons["backing.chord.5"], fourth = app.buttons["backing.chord.3"]
        sheetReveal(sixth, in: app)
        let sixthSymbol = symbol(of: sixth), fourthSymbol = symbol(of: fourth)
        sixth.tap()
        XCTAssertTrue(eventually { cursor.label.contains("bar 4, beat 1") }, cursor.label)
        sheetReveal(fourth, in: app)
        fourth.tap()
        XCTAssertTrue(eventually { cursor.label.contains("full") }, "Four bars written, the part is full: \(cursor.label)")
        let second = app.buttons["backing.slot.1"], third = app.buttons["backing.slot.2"]
        XCTAssertTrue(second.exists && second.label.hasPrefix(sixthSymbol), second.label)
        XCTAssertTrue(third.exists && third.label.hasPrefix(fourthSymbol), third.label)
        XCTAssertFalse(app.buttons["backing.slot.3"].exists, "2 + 1 + 1 bars, no gap and no fourth chord")
        shoot("56-chords-by-bars")

        // Each chord was one Undo: three bring back the demo's four 1-bar chords.
        let undoInSheet = app.buttons["backing.undo"]
        for _ in 0..<3 { XCTAssertTrue(eventually { undoInSheet.isEnabled }); undoInSheet.tap() }
        XCTAssertTrue(eventually { app.buttons["backing.slot.3"].exists }, "The four chords are back")
    }

    // MARK: 5 · Calmer or denser

    @MainActor func testACalmerOrDenserPartFromTheFormBandAndTheSheetIsOneUndo() {
        let app = launch()
        let glyph = app.buttons["grid.energy.0"]
        XCTAssertTrue(glyph.waitForExistence(timeout: 10), "The form band shows the part's version")
        XCTAssertEqual(glyph.label, "As written")
        glyph.tap()
        XCTAssertTrue(eventually { glyph.label == "Denser" }, glyph.label)
        shoot("56-form-band-denser")
        glyph.tap()
        XCTAssertTrue(eventually { glyph.label == "Calmer" }, glyph.label)
        undo(app)
        XCTAssertTrue(eventually { glyph.label == "Denser" }, "One Undo per change: \(glyph.label)")
        undo(app)
        XCTAssertTrue(eventually { glyph.label == "As written" }, glyph.label)

        // The same choice in the backing sheet.
        openBacking(app, expand: false)
        let calm = app.buttons["backing.energy.0"], written = app.buttons["backing.energy.1"], dense = app.buttons["backing.energy.2"]
        XCTAssertTrue(written.isSelected)
        calm.tap()
        XCTAssertTrue(eventually { calm.isSelected })
        shoot("56-backing-calmer")
        app.buttons["backing.undo"].tap()
        XCTAssertTrue(eventually { written.isSelected }, "Undo inside the sheet")
        dense.tap()
        XCTAssertTrue(eventually { dense.isSelected })
        closeBacking(app)
        XCTAssertTrue(eventually { glyph.label == "Denser" }, "The form band follows the sheet: \(glyph.label)")
    }

    // MARK: 6 · A hint under the lanes

    @MainActor func testHintUnderTheLanesRepeatsTheFirstBarInOneTap() {
        // A blank 4-bar song (the empty-jam fixture opens it on Jam).
        let app = launch("empty-jam", ["--hints"])
        let gridTab = app.buttons["Grid"].firstMatch
        XCTAssertTrue(gridTab.waitForExistence(timeout: 10))
        gridTab.tap()
        XCTAssertTrue(eventually(12) { self.hintKind(app) == "compose" }, "An empty song: describe it or start from templates (\(hintKind(app) ?? "no hint"))")
        shoot("56-hint-empty-song")

        // One chord in bar 1 and nothing after it.
        let firstChord = app.buttons["grid.empty-chord"]
        reveal(firstChord, in: app)
        firstChord.tap()
        let apply = app.buttons["chord.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 8))
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.navigationBars["Edit chord"].exists })

        let chip = any(app, "hint.chip")
        XCTAssertTrue(eventually(12) { self.hintKind(app) == "repeat-bar" }, "Only bar 1 has music: \(hintKind(app) ?? "no hint")")
        XCTAssertEqual(app.staticTexts["hint.text"].label, "Repeat bar 1")
        XCTAssertTrue(hasBars(4, in: app), songBars(app))
        // 58-LG: the hint floats on glass just above the tools, in the Grid's bottom safeAreaBar; the
        // lanes scroll on under it (they can scroll clear of it), so it sits below their top, not after their end.
        let lanes = visibleTimeline(app)
        XCTAssertFalse(lanes.isEmpty, "The lanes are on screen")
        XCTAssertGreaterThan(chip.frame.minY, lanes.minY, "hint \(chip.frame) below the top of the lanes \(lanes)")
        let tools = app.buttons["backing.open"]
        if tools.exists { XCTAssertLessThanOrEqual(chip.frame.maxY, tools.frame.minY + 1, "and above the tools") }
        shoot("56-hint-repeat-bar")

        let eight = app.buttons["hint.option.1"]
        XCTAssertTrue(eight.exists)
        XCTAssertEqual(eight.label, "8 bars")
        eight.tap()
        XCTAssertTrue(eventually { self.hasBars(8, in: app) }, "Bar 1 repeats to 8 bars in one tap: \(songBars(app))")
        // What next: the chords have no beat yet.
        XCTAssertTrue(eventually(12) { self.hintKind(app) == "add-rhythm" }, "The next hint follows the song: \(hintKind(app) ?? "no hint")")
        shoot("56-hint-next-step")
        undo(app)
        XCTAssertTrue(eventually { self.hasBars(4, in: app) }, "One Undo: \(songBars(app))")
    }

    // MARK: 7 · Compose with Claude

    @MainActor func testComposeWithAIAsksOnceThenPreviewsAndAppliesAsOneUndo() {
        let app = launch("grid", ["--ai-fixture"])
        XCTAssertTrue(eventually { self.hasBars(4, in: app) }, songBars(app))
        XCTAssertEqual(sectionCount(app), 1)
        let title = app.navigationBars["Compose with Claude"]
        let allow = app.buttons["ai.consent.allow"], compose = app.buttons["ai.compose"], backingCompose = app.buttons["backing.compose"]

        openBacking(app, expand: false)
        sheetReveal(backingCompose, in: app)
        backingCompose.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Compose with Claude opens from the backing sheet")
        // Consent is remembered on the device: a simulator that already allowed goes straight on.
        if allow.waitForExistence(timeout: 3) {
            XCTAssertTrue(app.buttons["ai.consent.later"].exists)
            shoot("56-ai-consent")
            reveal(allow, in: app)
            allow.tap()
        }
        reveal(compose, in: app)
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        // Asked once: closing and coming back goes straight to the request.
        app.buttons["ai.close"].tap()
        XCTAssertTrue(eventually { !title.exists })
        openBacking(app, expand: false)
        sheetReveal(backingCompose, in: app)
        backingCompose.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertFalse(allow.exists, "Consent is asked only before the first request")

        // Let the plan decide the form, so the change is easy to see (a 4-bar song becomes several parts).
        var freeForm = false
        let parts = app.buttons["ai.form"]
        reveal(parts, in: app)
        if parts.exists && parts.isHittable {
            parts.tap()
            let free = app.buttons["Claude decides the form"]
            if free.waitForExistence(timeout: 3) { free.tap(); freeForm = true } else { title.tap() }
        }
        reveal(compose, in: app)
        XCTAssertTrue(compose.exists && compose.isHittable)
        shoot("56-ai-request")
        compose.tap()

        let explanation = app.staticTexts["ai.explanation"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 15), "The plan is previewed before anything changes")
        XCTAssertTrue(explanation.label.contains("Fixture"), explanation.label)
        XCTAssertTrue(app.staticTexts["ai.cost"].exists, "The preview shows what the generation cost")
        XCTAssertTrue(any(app, "ai.part.0").exists, "Each part of the plan is listed")
        shoot("56-ai-preview")
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        XCTAssertTrue(apply.exists && apply.isHittable)
        apply.tap()
        XCTAssertTrue(eventually { !title.exists }, "Apply closes the composer")

        if freeForm {
            XCTAssertTrue(eventually { self.sectionCount(app) > 1 && !self.hasBars(4, in: app) }, "The plan's form is applied: \(songBars(app)), \(sectionCount(app)) parts")
            shoot("56-ai-applied")
            undo(app)
            XCTAssertTrue(eventually { self.sectionCount(app) == 1 && self.hasBars(4, in: app) }, "One Undo brings the song back: \(songBars(app))")
        } else {
            // Same parts and kept chords: the plan's bass shows in the song table.
            openBacking(app, expand: false)
            let bassCard = app.buttons["backing.card.0.bass"]
            sheetReveal(bassCard, in: app)
            XCTAssertTrue(eventually { bassCard.exists && !bassCard.label.contains("Root, held") }, "The plan chose a bass: \(bassCard.exists ? bassCard.label : "")")
            shoot("56-ai-applied")
            app.buttons["backing.undo"].tap()
            XCTAssertTrue(eventually { bassCard.label.contains("Root, held") }, "One Undo brings the song back: \(bassCard.label)")
            closeBacking(app)
        }
    }

    // MARK: 4 · Quick export

    @MainActor func testTouchAndHoldExportSendsTheSongAsMIDIStraightToSharing() {
        let app = launch()
        let export = app.buttons["export.open"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.press(forDuration: 1.3)
        let midi = app.buttons["Song as MIDI"]
        XCTAssertTrue(midi.waitForExistence(timeout: 5), "Touch and hold Export offers the common files")
        XCTAssertTrue(app.buttons["Song as WAV"].exists)
        shoot("56-quick-export-menu")
        midi.tap()
        let share = app.otherElements["ActivityListView"]
        XCTAssertTrue(share.waitForExistence(timeout: 20) || app.buttons["Copy"].exists || app.buttons["Save to Files"].exists || app.staticTexts["Save to Files"].exists,
                      "The MIDI file goes straight to the share sheet")
        XCTAssertFalse(app.navigationBars["Export"].exists, "No export sheet in between")
        shoot("56-quick-export-share")
    }
}
