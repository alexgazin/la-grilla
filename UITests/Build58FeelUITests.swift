import XCTest

/// Build 58 · Human feel in the backing sheet: four levels per part under "Version", a held segment
/// previews, A/B against the grid, the song's feel on the Song page, the strumming hand on the
/// strum texture, Claude's plan carrying a feel, and "Your style" learning it. Every choice is one
/// Undo. AI answers are canned (`--ai-fixture`), never the network.
final class Build58FeelUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String? = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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

    /// Opens an item of the Grid's "More studio tools" menu.
    @MainActor private func tool(_ app: XCUIApplication, _ identifier: String) {
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(identifier) is in the tools menu")
        item.tap()
    }

    /// Opens the backing sheet from the Grid's tools, pulled up to full height by its title bar.
    @MainActor private func openBacking(_ app: XCUIApplication) {
        let open = app.buttons["backing.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["backing.page.0"].waitForExistence(timeout: 10), "The backing sheet opens")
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

    /// Scrolls the open backing sheet until `element` can be tapped (up for rows below, down for
    /// controls scrolled off the top).
    @MainActor private func sheetReveal(_ element: XCUIElement, in app: XCUIApplication) {
        let page = app.scrollViews.containing(.button, identifier: "backing.page.0").firstMatch
        for _ in 0..<12 {
            if element.exists && element.isHittable { break }
            guard page.exists else { app.swipeUp(); continue }
            let above = element.exists && element.frame.maxY < page.frame.minY + 20
            if above { page.swipeDown() } else { page.swipeUp() }
        }
        // 58-LG: the sheet's rows run on to the bottom edge, where XCTest still calls a row hittable
        // but its tap in the home-indicator strip is lost.
        app.reach(element, in: app.sheetBand())
    }

    /// Stops playback started by a choice, so the next step starts from silence.
    @MainActor private func stopListening(_ app: XCUIApplication) {
        let listen = app.buttons["backing.listen"]
        if listen.exists, listen.label == "Stop" { listen.tap() }
    }

    // MARK: 1 · A feel on a part

    @MainActor func testAnOldSongIsOnTheGridAndAFeelIsOneUndo() {
        let app = launch()
        openBacking(app)
        let grid = app.buttons["backing.feel.0"], natural = app.buttons["backing.feel.2"]
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "The feel row sits under Version")
        XCTAssertTrue(grid.isSelected, "A song from before 58 plays on the grid")
        XCTAssertFalse(app.buttons["backing.undo"].isEnabled, "Nothing to undo yet")
        natural.tap()
        XCTAssertTrue(eventually { natural.isSelected }, "Natural is chosen for this part")
        XCTAssertTrue(app.buttons["backing.feel.reset"].waitForExistence(timeout: 5), "The part has its own feel: “Use the song's” is offered")
        stopListening(app)
        let capsule = app.buttons["backing.card.0.feel"]
        sheetReveal(capsule, in: app)
        XCTAssertTrue(capsule.exists, "The part's card shows its own feel")
        XCTAssertEqual(capsule.value as? String, "Natural")
        shoot("58-feel-natural")
        sheetReveal(app.buttons["backing.undo"], in: app)
        app.buttons["backing.undo"].tap()
        XCTAssertTrue(eventually { grid.isSelected }, "One Undo puts the part back on the grid")
        XCTAssertTrue(eventually { !app.buttons["backing.card.0.feel"].exists }, "No own feel, no capsule")
        XCTAssertFalse(app.buttons["backing.feel.reset"].exists)
        closeBacking(app)
    }

    // MARK: 2 · Hold to preview

    @MainActor func testHoldingAFeelPreviewsItWithoutChoosingIt() {
        let app = launch()
        openBacking(app)
        let grid = app.buttons["backing.feel.0"], loose = app.buttons["backing.feel.3"]
        XCTAssertTrue(loose.waitForExistence(timeout: 10))
        loose.press(forDuration: 2.0)
        XCTAssertTrue(eventually { (loose.value as? String ?? "") == "1 previews, not playing" }, "The hold played one preview: \(loose.value as? String ?? "")")
        XCTAssertTrue(eventually(3) { grid.isSelected }, "A hold only previews: the part stays on the grid")
        XCTAssertFalse(app.buttons["backing.undo"].isEnabled, "A preview changes nothing")
        shoot("58-feel-hold")
        closeBacking(app)
    }

    // MARK: 3 · A/B

    @MainActor func testABComparesTheGridWithTheFeelAndChangesNothing() {
        let app = launch()
        openBacking(app)
        let compare = app.buttons["backing.feel.compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10), "A/B sits next to the feel segments")
        compare.tap()
        let a = app.buttons["backing.feel.a"], b = app.buttons["backing.feel.b"], stop = app.buttons["backing.feel.stop"]
        XCTAssertTrue(b.waitForExistence(timeout: 5), "The comparison opens in place of the row")
        XCTAssertTrue(a.exists && a.label.contains("On the grid"), a.label)
        XCTAssertTrue(b.label.contains("Natural"), "On the grid compares with Natural: \(b.label)")
        XCTAssertTrue(eventually { b.isSelected }, "B plays first")
        a.tap()
        XCTAssertTrue(eventually { a.isSelected }, "Both sides play the same bars")
        shoot("58-feel-ab")
        XCTAssertTrue(stop.exists)
        stop.tap()
        XCTAssertTrue(eventually { app.buttons["backing.feel.0"].exists && !b.exists }, "Stop folds the comparison back into the row")
        XCTAssertTrue(app.buttons["backing.feel.0"].isSelected)
        XCTAssertFalse(app.buttons["backing.undo"].isEnabled, "Comparing changes nothing")
        closeBacking(app)
    }

    // MARK: 4 · The song's feel and the strumming hand

    @MainActor func testTheSongsFeelAndTheStrummingHand() {
        let app = launch()
        openBacking(app)
        let song = app.buttons["backing.song-feel"]
        sheetReveal(song, in: app)
        XCTAssertTrue(song.exists, "The Song page has the song's feel")
        XCTAssertTrue(song.label.contains("On the grid"), song.label)
        song.tap()
        // The part's Feel segments ("backing.feel.3" is also "Loose") stay in the tree while the menu
        // is open, so the menu's item is found by its own identifier.
        let loose = app.buttons["backing.song-feel.loose"]
        XCTAssertTrue(loose.waitForExistence(timeout: 5), "The four feels are offered")
        XCTAssertEqual(loose.label, "Loose")
        loose.tap()
        XCTAssertTrue(eventually { song.label.contains("Loose") }, song.label)
        XCTAssertFalse(app.buttons["backing.card.0.feel"].exists, "Parts follow the song: no own feel")
        let partLoose = app.buttons["backing.feel.3"]
        sheetReveal(partLoose, in: app)
        XCTAssertTrue(eventually { partLoose.isSelected }, "The part plays the song's feel")
        shoot("58-song-feel")

        let texturePage = app.buttons["backing.page.4"]
        sheetReveal(texturePage, in: app)
        texturePage.tap()
        let strum = app.buttons["backing.texture.strum"]
        sheetReveal(strum, in: app)
        strum.tap()
        XCTAssertTrue(eventually { strum.isSelected })
        stopListening(app)
        let lazy = app.buttons["backing.strum.hand.2"]
        sheetReveal(lazy, in: app)
        XCTAssertTrue(lazy.exists, "The chosen strum opens the Hand row")
        XCTAssertTrue(any(app, "backing.strum.figure").exists, "A picture of the strokes")
        lazy.tap()
        XCTAssertTrue(eventually { lazy.isSelected })
        XCTAssertTrue(eventually { self.any(app, "backing.strum.ms").label.contains("45") }, any(app, "backing.strum.ms").label)
        shoot("58-strum-lazy")
        stopListening(app)
        let undo = app.buttons["backing.undo"]
        sheetReveal(undo, in: app)
        undo.tap()
        XCTAssertTrue(eventually { self.any(app, "backing.strum.ms").label.contains("32") }, "One Undo per choice: the normal hand")
        closeBacking(app)
    }

    // MARK: 5 · Claude's plan carries a feel

    @MainActor func testTheComposersPlanCarriesAFeelAndIsOneUndo() {
        let app = launch()
        let title = app.navigationBars["Compose with Claude"]
        let allow = app.buttons["ai.consent.allow"], compose = app.buttons["ai.compose"], backingCompose = app.buttons["backing.compose"]
        openBacking(app)
        sheetReveal(backingCompose, in: app)
        backingCompose.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        if allow.waitForExistence(timeout: 3) { reveal(allow, in: app); allow.tap() }
        reveal(compose, in: app)
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        compose.tap()
        let part = any(app, "ai.part.0")
        XCTAssertTrue(part.waitForExistence(timeout: 15), "The plan is previewed part by part")
        XCTAssertTrue(part.label.contains("Natural"), "Each part names its feel: \(part.label)")
        shoot("58-ai-feel")
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !title.exists }, "Apply closes the composer")
        openBacking(app)
        let natural = app.buttons["backing.feel.2"]
        sheetReveal(natural, in: app)
        XCTAssertTrue(eventually { natural.isSelected }, "The song now plays Natural")
        XCTAssertTrue(any(app, "backing.song-feel").label.contains("Natural"), "The song takes the plan's most common feel")
        app.buttons["backing.undo"].tap()
        XCTAssertTrue(eventually { app.buttons["backing.feel.0"].isSelected }, "One Undo brings the song back on the grid")
        closeBacking(app)
    }

    // MARK: 6 · Your style learns the feel

    @MainActor func testYourStyleLearnsTheFeelOfAnAppliedStyle() {
        let app = launch("grid", ["--style-memory"])
        tool(app, "tools.restyle")
        let acoustic = app.buttons["restyle.genre.acoustic"]
        XCTAssertTrue(acoustic.waitForExistence(timeout: 10))
        acoustic.tap()
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        apply.tap()
        app.buttons["restyle.close"].tap()
        XCTAssertTrue(eventually { !app.buttons["restyle.close"].exists })
        tool(app, "settings.open")
        let link = app.buttons["ai.style-memory"]
        reveal(link, in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        // 58-LG: Settings runs on to the bottom edge; the row sat in the home-indicator strip (y 940),
        // hittable for XCTest but deaf to its tap.
        app.reach(link, in: app.sheetBand())
        link.tap()
        let feel = any(app, "style.feel")
        reveal(feel, in: app)
        XCTAssertTrue(feel.waitForExistence(timeout: 5), "“Feel” is a category of Your style")
        shoot("58-style-feel")
    }
}
