import XCTest

/// Build 58 · Р6 "Studio mix": the sheet from the Mixer (the master strip's studio button, or its
/// menu on a short screen), the switch, the rooms, the A/B at equal loudness, one Undo per change,
/// the offer on a song from before 58, Settings › "Sound for new songs".
/// The launch song is the demo, saved before any 58 setting: an "older song" with the studio off.
final class Build58StudioUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String? = "mixer", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        // "studio-mix.seen" lives in the app's defaults, which outlast a launch: the first test (or the
        // screenshot run) to open the sheet hid the Mixer button's dot from every later one. The
        // argument domain gives each launch a device that has not seen the sheet yet.
        app.launchArguments = ["--uitesting", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-studio-mix.seen", "NO"]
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

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Scrolls the studio sheet until `element` can be tapped (the sheet opens at half height).
    @MainActor private func sheetReveal(_ element: XCUIElement, in app: XCUIApplication) {
        let page = app.scrollViews.containing(.any, identifier: "studio-mix.toggle").firstMatch
        for _ in 0..<10 {
            if element.exists && element.isHittable { break }
            guard page.exists else { app.swipeUp(); continue }
            let above = element.exists && element.frame.maxY < page.frame.minY + 20
            if above { page.swipeDown() } else { page.swipeUp() }
        }
        // 58-LG: the half-height glass sheet runs on to its bottom edge; a tap there is lost.
        app.reach(element, in: app.sheetBand())
    }

    /// The Mixer's studio button; on a short screen the master strip hides it and its menu has it.
    @MainActor private func openStudio(_ app: XCUIApplication) {
        let button = app.buttons["mixer.studio"]
        if button.waitForExistence(timeout: 10), button.isHittable {
            XCTAssertTrue((button.value as? String ?? "").contains("new"), "A dot marks it until the first visit")
            button.tap()
        } else {
            let master = app.buttons["mixer.master-menu"]
            XCTAssertTrue(master.waitForExistence(timeout: 5))
            master.tap()
            let item = app.buttons["mixer.master.studio"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "The master menu offers the studio mix")
            item.tap()
        }
        XCTAssertTrue(any(app, "studio-mix.toggle").waitForExistence(timeout: 10), "The studio mix sheet is open")
    }

    @MainActor private func isOn(_ toggle: XCUIElement) -> Bool { (toggle.value as? String) == "1" }

    /// Flips a SwiftUI toggle by its switch (a tap on the row's label does not flip it).
    @MainActor private func flip(_ toggle: XCUIElement, to on: Bool) {
        guard isOn(toggle) != on else { return }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if !eventually(3, { self.isOn(toggle) == on }) {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        }
        XCTAssertTrue(eventually { self.isOn(toggle) == on }, "\(toggle.identifier) is \(on ? "on" : "off")")
    }

    @MainActor private func undo(_ app: XCUIApplication) {
        let button = app.buttons["studio-mix.undo"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { button.isEnabled }, "Something to undo")
        button.tap()
    }

    // MARK: Tests

    @MainActor func testAnOlderSongShowsTheOfferAndPlaysAsBefore() {
        let app = launch()
        openStudio(app)
        let toggle = any(app, "studio-mix.toggle")
        XCTAssertFalse(isOn(toggle), "A song from before 58 has the studio off")
        XCTAssertTrue(any(app, "studio-mix.offer").exists, "and offers it")
        let little = app.buttons["studio-mix.room.1"]
        XCTAssertTrue(little.exists && little.isSelected, "The room shown is the song's genre room (A little without a genre)")
        XCTAssertFalse(app.buttons["studio-mix.undo"].isEnabled, "Opening the sheet changes nothing")
        shoot("58-studio-offer")
        // 58: the sheet sits on the system glass; its toolbar button is found by identifier, wherever the
        // glass toolbar groups it. 66: every choice is one Undo, so the sheet has one Close on the leading side.
        let close = app.sheetClose("studio-mix")
        XCTAssertTrue(close.exists && close.isHittable, "Close is in the sheet's toolbar")
        close.tap()
        XCTAssertTrue(eventually { !self.any(app, "studio-mix.toggle").exists }, "Close closes the studio mix")
    }

    @MainActor func testTheSwitchAndARoomAreOneUndoEach() {
        let app = launch()
        openStudio(app)
        let toggle = any(app, "studio-mix.toggle")
        flip(toggle, to: true)
        XCTAssertTrue(eventually { !self.any(app, "studio-mix.offer").exists }, "The offer goes once the studio is on")
        let spacious = app.buttons["studio-mix.room.2"], little = app.buttons["studio-mix.room.1"]
        sheetReveal(spacious, in: app)
        spacious.tap()
        XCTAssertTrue(eventually { spacious.isSelected }, "Spacious is chosen")
        XCTAssertTrue(any(app, "studio-mix.glue").exists && any(app, "studio-mix.limiter").exists)
        XCTAssertTrue(isOn(any(app, "studio-mix.limiter")), "The limiter comes on with the studio")
        shoot("58-studio-on")
        undo(app)
        XCTAssertTrue(eventually { little.isSelected && !spacious.isSelected }, "One Undo brings the room back")
        XCTAssertTrue(isOn(toggle), "and only the room")
        undo(app)
        XCTAssertTrue(eventually { !self.isOn(toggle) }, "One more Undo turns the studio off")
        XCTAssertTrue(eventually { self.any(app, "studio-mix.offer").exists })
    }

    @MainActor func testTheComparisonPlaysAtMatchedLoudness() {
        let app = launch()
        openStudio(app)
        let level = any(app, "studio-mix.level")
        sheetReveal(app.buttons["studio-mix.b"], in: app)
        XCTAssertTrue(level.waitForExistence(timeout: 60), "Both sides are rendered and measured")
        XCTAssertTrue(level.label.hasPrefix("Loudness matched: both "), level.label)
        XCTAssertTrue(level.label.hasSuffix(" LUFS"), level.label)
        let a = app.buttons["studio-mix.a"], b = app.buttons["studio-mix.b"], stop = app.buttons["studio-mix.stop"]
        b.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "B plays")
        XCTAssertTrue(eventually { b.isSelected })
        a.tap()
        XCTAssertTrue(eventually { a.isSelected && !b.isSelected }, "A plays from the same bar")
        shoot("58-studio-ab")
        stop.tap()
        XCTAssertTrue(eventually { !stop.exists }, "Stop ends the comparison")
        XCTAssertFalse(app.buttons["studio-mix.undo"].isEnabled, "Listening changes nothing")
    }

    @MainActor func testSettingsHaveSoundForNewSongs() {
        let app = launch("settings")
        let studio = app.switches["settings.sound.studio-mix"]
        for _ in 0..<12 { if studio.exists && studio.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(studio.exists, "Settings › Sound for new songs › Studio mix")
        XCTAssertTrue(isOn(studio), "New songs start with the studio mix")
        // 84: the list makes its rows as they come near, and the first row can stand at the very bottom.
        let feel = any(app, "settings.sound.feel"), touch = app.switches["settings.sound.touch"]
        for _ in 0..<4 { if feel.exists && touch.exists { break }; app.swipeUp(velocity: .slow) }
        XCTAssertTrue(feel.exists, "Settings › Sound for new songs › Feel")
        XCTAssertTrue(touch.exists, "Settings › Sound for new songs › Touch strength")
        shoot("58-settings-sound")
        let thisSong = app.buttons["settings.sound.this-song"]
        for _ in 0..<4 { if thisSong.exists && thisSong.isHittable { break }; app.swipeUp() }
        thisSong.tap()
        XCTAssertTrue(any(app, "studio-mix.toggle").waitForExistence(timeout: 10), "Settings open this song's studio mix")
        XCTAssertFalse(isOn(any(app, "studio-mix.toggle")), "The settings never change an older song")
    }
    // 59: What's New lists build 59 now; its Try it is checked in Build59VoiceUITests.
}
