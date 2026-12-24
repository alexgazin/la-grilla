import XCTest

/// Build 59 · The instrument library (BUILD59_DESIGN §12, group D): the browser by family, RU/EN
/// search, favourites and recent, hold to preview, the genre sort, recorded kits in the beat
/// machine, own pads across a kit change, and 58 songs unchanged. Packs never touch the network:
/// `--uitesting` means `--pack-source=none`. Checks that need a catalog instrument the build does not
/// carry (group B's library) are skipped, not failed.
final class Build59LibraryUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--pack-source=none",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--screen", screen] + extra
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

    @MainActor private func trackSound(_ app: XCUIApplication, _ role: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sound.track.\(role).")).firstMatch
    }

    /// Mixer → the track's Sound → the instrument (or kit) card: the browser's home.
    @MainActor private func openBrowser(_ app: XCUIApplication, role: String = "harmony") -> XCUIElement {
        app.buttons["Mixer"].tap()
        let sound = trackSound(app, role)
        XCTAssertTrue(sound.waitForExistence(timeout: 10)); sound.tap()
        let card = app.buttons[role == "drums" ? "sound.kit" : "sound.banks"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        // 64: once a recorded instrument plays the track, the sheet shows more above the card and the
        // card sits under the floating bar at the screen edge (a sliver counts as hittable, a tap
        // there misses it). A swipe through the middle starts on a palette card that answers a press
        // and does not scroll, so drag at the side margin until the card is clear above the bar.
        var band = app.sheetBand()
        let bar = app.buttons["sound.apply"]
        if bar.exists, bar.frame.minY > band.lowerBound + 120 { band = band.lowerBound...min(band.upperBound, bar.frame.minY - 4) }
        XCTAssertTrue(app.reach(card, in: band), "The instrument card can be brought above the floating bar")
        card.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10), "The browser is pushed with its search")
        return sound
    }

    @MainActor private func openFamily(_ app: XCUIApplication, _ family: String) -> Bool {
        let tile = app.buttons["sound-bank.family.\(family)"]
        reveal(tile, in: app)
        guard tile.waitForExistence(timeout: 5) else { return false }
        tile.tap()
        return true
    }

    @MainActor private func search(_ app: XCUIApplication, _ text: String) {
        let field = app.searchFields.firstMatch
        field.tap()
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    /// 63 · An Apply that lands closes the whole Sound sheet (a toast names the track and its instrument):
    /// neither the browser's bar nor the sheet's is left. An Apply that fails keeps them, with its error.
    @MainActor private func appliedAndClosed(_ app: XCUIApplication) {
        let closed = eventually(30) { !app.buttons["sound-bank.apply"].exists && !app.buttons["sound.apply"].exists && !app.buttons["sound.cancel"].exists }
        let error = any(app, "sound-bank.error")
        XCTAssertTrue(closed, "Apply closes the track's Sound sheet: \(error.exists ? error.label : "no error shown")")
    }

    // MARK: 1 · A family, an instrument, Apply

    @MainActor func testBrowserFamilyApply() throws {
        let app = launch()
        let harmony = openBrowser(app)
        try XCTSkipUnless(openFamily(app, "strings"), "The catalog has no strings yet (group B)")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND NOT identifier ENDSWITH '.star'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let id = String(row.identifier.dropFirst("sound-bank.row.".count))
        let label = row.label
        row.tap()
        XCTAssertTrue(any(app, "sound-bank.tier.\(id)").exists, "Every catalog row has its tier badge")
        XCTAssertTrue(any(app, "sound-bank.detail.\(id)").waitForExistence(timeout: 5), "The chosen row opens its detail")
        let use = app.buttons["sound-bank.apply"]
        XCTAssertTrue(use.isHittable, "Apply floats on the bottom bar")
        XCTAssertTrue(use.label.hasPrefix("Apply"), "One verb in the Sound sheet: \(use.label)")
        XCTAssertTrue(app.buttons["sound-bank.in-song"].exists, "In my song sits next to Apply")
        shoot("59-browser-strings")
        use.tap()
        appliedAndClosed(app)
        XCTAssertTrue(eventually { (harmony.value as? String).map { name in label.hasPrefix(name) } == true },
                      "The track names the instrument: \(String(describing: harmony.value)) / \(label)")
    }

    /// 84 · A cover is cut to its frame only for the eye: its unseen edges took the touches of the tile above, so a tap on the last
    /// line of a family's tile opened the family under it.
    @MainActor func testATapOnTheFootOfAFamilyOpensThatFamily() {
        let app = launch()
        _ = openBrowser(app)
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.family.'"))
        XCTAssertTrue(app.reach(tiles.firstMatch, in: app.sheetBand()), "The families can be brought into view")
        // A tile with another one right under it.
        let shown = tiles.allElementsBoundByIndex.filter { app.isClear($0, in: app.sheetBand()) }.map { (name: $0.label, frame: $0.frame) }
        let upper = shown.first { tile in shown.contains { abs($0.frame.minX - tile.frame.minX) < 4 && $0.frame.minY > tile.frame.minY + 40 } }
        guard let upper else { return XCTFail("Two rows of families are in view: \(shown.map(\.name))") }
        let name = upper.name.components(separatedBy: ",")[0]
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: upper.frame.midX, dy: upper.frame.maxY - 5)).tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10), "The foot of “\(name)” opens \(name)")
    }

    // MARK: 1b · 63 · Chosen in the browser, back without Apply: the sheet offers it

    @MainActor func testBackFromTheBrowserOffersTheChosenInstrument() {
        let app = launch()
        app.buttons["Mixer"].tap()
        let harmony = trackSound(app, "harmony")
        XCTAssertTrue(harmony.waitForExistence(timeout: 10))
        XCTAssertNotEqual(harmony.value as? String, "Acoustic piano", "The song starts on another sound")
        harmony.tap()
        let card = app.buttons["sound.banks"]
        XCTAssertTrue(card.waitForExistence(timeout: 10)); card.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10), "The browser is pushed with its search")
        XCTAssertTrue(openFamily(app, "keys"))
        let preview = app.buttons["sound-bank.preview.piano"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        preview.tap()
        let use = app.buttons["sound-bank.apply"]
        XCTAssertTrue(use.waitForExistence(timeout: 5), "The instrument heard with its button is the one chosen")
        let title = use.label
        // Back twice: the family, then the browser's home.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let apply = app.buttons["sound.apply"]
        XCTAssertTrue(eventually { apply.label == title && apply.isEnabled },
                      "The sheet offers the chosen instrument, never the old palette: \(apply.label) / \(title)")
        apply.tap()
        appliedAndClosed(app)
        XCTAssertTrue(eventually { harmony.value as? String == "Acoustic piano" }, "The mixer names it: \(String(describing: harmony.value))")
        shoot("63-sheet-applies-the-chosen-instrument")
    }

    // MARK: 2 · Russian and English search

    @MainActor func testSearchRussianAndEnglish() throws {
        let app = launch()
        _ = openBrowser(app)
        search(app, "violin")
        let violin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND identifier CONTAINS 'violin' AND NOT identifier ENDSWITH '.star'")).firstMatch
        try XCTSkipUnless(violin.waitForExistence(timeout: 5), "The catalog has no violin yet (group B)")
        XCTAssertTrue(eventually { violin.isHittable }, "82: the suggestions do not cover what the search found")
        let id = violin.identifier
        search(app, "скрипка")
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "«скрипка» finds the same row as “violin”")
        search(app, "zzzz")
        XCTAssertTrue(any(app, "sound-bank.empty").waitForExistence(timeout: 5), "Nothing found shows the empty state")
        shoot("59-browser-search-empty")
    }

    // MARK: 3 · Favourites and recent

    @MainActor func testFavoritesAndRecent() {
        let app = launch()
        _ = openBrowser(app)
        XCTAssertTrue(openFamily(app, "keys"))
        let star = app.buttons["sound-bank.row.piano.star"]
        XCTAssertTrue(star.waitForExistence(timeout: 10)); star.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let favorite = app.buttons["sound-bank.favorite.piano"]
        reveal(favorite, in: app)
        XCTAssertTrue(favorite.waitForExistence(timeout: 5), "A starred instrument is in Favorites")
        favorite.tap()
        app.buttons["sound-bank.apply"].tap()
        appliedAndClosed(app)
        // Reopened: the browser's home is pushed (its search field) before Recently used is looked
        // for; swiping while the push still animated scrolled the section away.
        _ = openBrowser(app)
        let recent = app.buttons["sound-bank.recent.piano"]
        if !recent.waitForExistence(timeout: 3) { reveal(recent, in: app) }
        XCTAssertTrue(recent.waitForExistence(timeout: 5), "A used instrument is in Recently used")
        shoot("59-browser-favorites-recent")
    }

    // MARK: 4 · Hold to preview

    @MainActor func testHoldToPreview() {
        let app = launch()
        _ = openBrowser(app)
        XCTAssertTrue(openFamily(app, "keys"))
        let row = app.buttons["sound-bank.row.piano"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 0.6)
        XCTAssertTrue(eventually { (row.value as? String)?.hasPrefix("1 ") == true }, "The hold played one example: \(String(describing: row.value))")
        XCTAssertTrue(eventually { (row.value as? String)?.contains("not playing") == true }, "Letting go stops it")
        XCTAssertFalse(app.buttons["sound-bank.apply"].exists, "A hold does not choose the row")
        let preview = app.buttons["sound-bank.preview.piano"]
        preview.tap()
        XCTAssertTrue(eventually(15) { preview.value as? String == "playing" }, "The 44 pt button plays the example")
        preview.tap()
        XCTAssertTrue(eventually { preview.value as? String == "not playing" })
    }

    // MARK: 5 · For genre

    @MainActor func testGenreSort() throws {
        let app = launch("grid", ["--sheet", "beatMachine"])
        let genre = app.buttons["beat.genre.lofi"]
        XCTAssertTrue(genre.waitForExistence(timeout: 15)); genre.tap()
        let preset = app.buttons["beat.preset.lofi-chill"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5)); preset.tap()
        let apply = app.buttons["beat.apply"]
        reveal(apply, in: app)
        XCTAssertTrue(eventually(20) { apply.isEnabled }); apply.tap()
        XCTAssertTrue(eventually(20) { !app.buttons["beat.apply"].exists }, "The beat is in the song")
        _ = openBrowser(app)
        app.buttons["sound-bank.sort"].tap()
        let sortGenre = app.buttons["sound-bank.sort.genre"]
        XCTAssertTrue(sortGenre.waitForExistence(timeout: 5))
        XCTAssertTrue(sortGenre.label.contains("Lo-fi"), "The song's genre comes from its lo-fi kit: \(sortGenre.label)")
        sortGenre.tap()
        XCTAssertTrue(openFamily(app, "keys"))
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND NOT identifier ENDSWITH '.star'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let id = String(first.identifier.dropFirst("sound-bank.row.".count))
        try XCTSkipUnless(any(app, "sound-bank.tier.\(id)").exists, "No lo-fi recording in Keys on this build (the studio piano needs group A's LGS2 kernel)")
        XCTAssertTrue(first.label.contains("for lo-fi"), "The genre's instruments come first: \(first.label)")
        shoot("59-browser-genre-sort")
    }

    // MARK: 6 · A recorded kit in the beat machine

    @MainActor func testRecordedKitInBeatMachine() throws {
        let app = launch("grid", ["--sheet", "beatMachine"])
        XCTAssertTrue(app.buttons["beat.apply"].waitForExistence(timeout: 15))
        let recorded = app.buttons["beat.kits.0"]
        reveal(recorded, in: app)
        try XCTSkipUnless(recorded.exists, "The catalog has no recorded kit yet (group B)")
        recorded.tap()
        let kit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'beat.kit.' AND NOT identifier ENDSWITH '.tier' AND identifier != 'beat.kit.more' AND identifier != 'beat.kit.notice'")).firstMatch
        XCTAssertTrue(kit.waitForExistence(timeout: 5)); kit.tap()
        let name = kit.label.components(separatedBy: ",").first ?? kit.label
        shoot("59-beat-machine-recorded")
        let apply = app.buttons["beat.apply"]
        reveal(apply, in: app)
        XCTAssertTrue(eventually(20) { apply.isEnabled }); apply.tap()
        XCTAssertTrue(eventually(20) { !app.buttons["beat.apply"].exists })
        app.buttons["Mixer"].tap()
        let drums = trackSound(app, "drums")
        XCTAssertTrue(drums.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually { (drums.value as? String).map { value in name.contains(value) || value.contains(name) } == true },
                      "The drum track names the recorded kit: \(String(describing: drums.value)) / \(name)")
    }

    // MARK: 7 · Own pads survive a kit change

    /// Jam opens on the pads; the lanes, with the mark of a pad's own sample, are under Steps.
    @MainActor private func openSteps(_ app: XCUIApplication) {
        let steps = app.buttons["Steps"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reach(steps, in: app.studioBand(), x: 8))
        steps.tap()
    }

    @MainActor func testOwnPadsSurviveKitChange() throws {
        let app = launch("jam", ["--library-own-pads"])
        let own = any(app, "drum.lane.0.own")
        openSteps(app)
        XCTAssertTrue(own.waitForExistence(timeout: 10), "Pad 0 says that it keeps its own sample")
        _ = openBrowser(app, role: "drums")
        XCTAssertTrue(openFamily(app, "drumKit"))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND NOT identifier ENDSWITH '.star'"))
        // The kit of the starting song is none of the page's rows: then nothing is chosen there.
        let chosen = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound-bank.row.' AND selected == true")).firstMatch
        let current = chosen.exists ? chosen.identifier : ""
        let other = (0..<rows.count).map { index in rows.element(boundBy: index) }.first { row in row.identifier != current && (row.label.contains("Recording") || row.label.contains("Light")) }
        XCTAssertNotNil(other, "The browser offers another recorded kit")
        other?.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'keeps your own sample'")).firstMatch.waitForExistence(timeout: 10), "The kit change says which pads keep their samples")
        app.buttons["sound-bank.apply"].tap()
        appliedAndClosed(app)
        app.buttons["Jam"].tap()
        if !own.waitForExistence(timeout: 3) { openSteps(app) }
        XCTAssertTrue(own.waitForExistence(timeout: 10), "Pad 0 keeps its own sample over the new kit")
        shoot("59-own-pads")
    }

    // MARK: 8 · Songs from 58 are unchanged

    @MainActor func testLegacySongsUnchanged() throws {
        let app = launch("jam")
        let harmony = openBrowser(app)
        XCTAssertTrue(openFamily(app, "keys"))
        let piano = app.buttons["sound-bank.row.piano"]
        XCTAssertTrue(piano.waitForExistence(timeout: 10)); piano.tap()
        app.buttons["sound-bank.apply"].tap()
        appliedAndClosed(app)
        XCTAssertTrue(eventually { harmony.value as? String == "Acoustic piano" })
        harmony.tap()
        let upgrade = app.buttons["sound.upgrade"]
        try XCTSkipUnless(upgrade.waitForExistence(timeout: 3), "The studio piano needs the LGS2 kernel (group A)")
        upgrade.tap()
        let badge = any(app, "sound.badge")
        XCTAssertTrue(eventually(30) { badge.label.contains("3 layers") }, "The 58 badge: \(badge.label)")
        XCTAssertFalse(any(app, "sound.full-offer").exists, "No pack offer without a pack source")
        app.buttons["sound.cancel"].tap()
        XCTAssertTrue(eventually { harmony.value as? String == "Studio piano" })
        XCTAssertTrue(harmony.label.hasPrefix("Sound for"), "The mixer chip stays “Sound”")
        app.buttons["Grid"].firstMatch.tap()
        XCTAssertFalse(any(app, "studio.tier-notice").exists, "No version banner for a 58 song")
        XCTAssertFalse(any(app, "studio.missing-notice").exists)
        XCTAssertFalse(any(app, "studio.newer-notice").exists)
        shoot("59-legacy-song")
    }
}
