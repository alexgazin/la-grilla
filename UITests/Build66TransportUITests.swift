import XCTest

/// 66 · The transport, loop, playhead, mixer and haptics against the December 2026 guidelines report: a drag along
/// the ruler draws the loop and turns it on, its edge moves it, the loop switch keeps the loop while off and its
/// menu skips or removes it; «К плейхеду» brings the bars back to the playhead; Undo sits in the transport capsule;
/// the phone's mixer is a list with «Снять все соло» and a channel's details; Settings has the follow and the
/// haptics switches.
final class Build66TransportUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    private let bar = 3840.0

    @MainActor private func launch(screen: String = "grid") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--claude-stub", "--project-store-id", UUID().uuidString,
                               "--screen", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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

    /// The first line of the runtime trace (`CURRENT | ready=… loopEnabled=… loopRangeStart=… actualTick=…`).
    @MainActor private func current(_ app: XCUIApplication) -> String {
        (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
    }
    @MainActor private func field(_ key: String, _ app: XCUIApplication) -> String? {
        current(app).split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }
    @MainActor private func tick(_ app: XCUIApplication) -> Double { Double(field("actualTick", app) ?? "") ?? -1 }
    @MainActor private func playing(_ app: XCUIApplication) -> Bool { field("actualPlaying", app) == "1" }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Projects › Whole song › Build › Take: the 48-bar song (six parts of 8 bars, canned with `--claude-stub`).
    @MainActor private func wholeSong(_ app: XCUIApplication) {
        app.buttons["Projects"].tap()
        let card = app.buttons["project.whole-song"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Projects offers a whole song")
        card.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        let build = app.buttons["song.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5) && build.isEnabled)
        build.tap()
        let take = app.buttons["song.take"]
        // 85: as in Build65GridUITests; the last step alone took 90 seconds on an Intel machine.
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: Host.pace > 1 ? 150 : 45) && take.exists, "The song is built")
        take.tap()
        XCTAssertTrue(eventually(20) { self.app(app, hasBars: 48) }, "The 48-bar song is open: \(current(app))")
    }
    @MainActor private func app(_ app: XCUIApplication, hasBars count: Int) -> Bool {
        let header = app.staticTexts["grid.zoom-diagnostics"]
        return header.exists && header.label == "\(count) bars"
    }

    @MainActor private func stop(_ app: XCUIApplication) {
        let stop = app.buttons["Stop"].firstMatch
        if stop.exists { stop.tap() }
        XCTAssertTrue(eventually { !self.playing(app) })
    }

    /// Touch and hold the loop switch: its menu.
    @MainActor private func loopMenu(_ app: XCUIApplication, item: String) {
        // 85: the finger stays until a slow machine has opened the menu; let go before, the hold counts as a tap and turns the loop off.
        app.buttons["transport.loop"].firstMatch.press(forDuration: 1.0 * Host.pace)
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "The loop switch's menu offers \(item)")
        button.tap()
    }

    // MARK: The loop on the ruler

    /// Logic's cycle area on the Grid's ruler: a drag along the bar numbers draws the loop (on at once), the loop
    /// switch keeps it while off and brings it back, a drag from its end moves the end, the menu removes it, and a
    /// tap on a bar number still picks the bar ("Loop these bars" loops the pick).
    @MainActor func testADragAlongTheRulerDrawsTheLoopAndTheSwitchKeepsIt() {
        let app = launch()
        let first = app.buttons["grid.bar.0"], second = app.buttons["grid.bar.1"], third = app.buttons["grid.bar.2"]
        XCTAssertTrue(first.waitForExistence(timeout: 10) && second.exists && third.exists, "Bar numbers sit on the ruler")
        let chip = app.buttons["transport.loop-chip"]
        XCTAssertFalse(chip.exists, "The sketch loops whole: nothing is held yet")

        first.press(forDuration: 0.1, thenDragTo: second)
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "true" && self.field("loopRangeCount", app) == String(Int(2 * self.bar)) },
                      "The drag drew bars 1–2 and turned the loop on: \(current(app))")
        XCTAssertEqual(field("loopRangeStart", app), "0")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "A loop on part of the song shows on the transport")
        shoot("66-loop-drawn")

        // Off keeps the loop's bars; on brings them back where they were drawn.
        let loop = app.buttons["transport.loop"].firstMatch
        loop.tap()
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "false" }, current(app))
        loop.tap()
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "true" }, current(app))
        XCTAssertEqual(field("loopRangeStart", app), "0", "The loop came back where it was drawn")
        XCTAssertEqual(field("loopRangeCount", app), String(Int(2 * bar)), "with its two bars")

        // A drag from the loop's end moves the end a bar on.
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: third.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)))
        XCTAssertTrue(eventually { self.field("loopRangeCount", app) == String(Int(3 * self.bar)) }, "The end moved to bar 3: \(current(app))")
        XCTAssertEqual(field("loopRangeStart", app), "0", "The start stayed")

        // Remove loop: off, and its bars are forgotten.
        loopMenu(app, item: "transport.loop.remove")
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "false" }, current(app))
        XCTAssertTrue(eventually(5) { !chip.exists }, "The chip leaves with the loop")

        // A tap on a bar number still picks the bar; "Loop these bars" loops the pick.
        second.tap()
        XCTAssertTrue(any(app, "grid.selection").waitForExistence(timeout: 5), "A tap on a bar number still selects the bar")
        let loopBars = app.buttons["grid.selection.loop"]
        XCTAssertTrue(loopBars.waitForExistence(timeout: 5), "The selection can become the loop")
        loopBars.tap()
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "true" && self.field("loopRangeStart", app) == String(Int(self.bar)) },
                      "Bar 2 loops: \(current(app))")
        XCTAssertEqual(field("loopRangeCount", app), String(Int(bar)))
    }

    /// "Skip loop" from the switch's menu: the loop lets go and the song plays on from the bar after it; the loop's
    /// bars stay for the switch.
    @MainActor func testSkipLoopPlaysOnFromTheBarAfterTheLoop() {
        let app = launch()
        wholeSong(app)
        let second = app.buttons["grid.bar.1"], third = app.buttons["grid.bar.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 10) && third.exists)
        second.press(forDuration: 0.1, thenDragTo: third)
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "true" && self.field("loopRangeStart", app) == String(Int(self.bar)) },
                      "The drag drew bars 2–3: \(current(app))")
        XCTAssertEqual(field("loopRangeCount", app), String(Int(2 * bar)))

        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(eventually { self.playing(app) })
        XCTAssertTrue(eventually(20) { let t = self.tick(app); return t >= self.bar && t < 3 * self.bar }, "Playback is inside the loop: \(current(app))")
        loopMenu(app, item: "transport.loop.skip")
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "false" }, current(app))
        XCTAssertTrue(playing(app), "Skip loop keeps the song playing")
        XCTAssertTrue(eventually(20) { self.tick(app) > 3.5 * self.bar }, "The song played on past the loop: \(current(app))")
        stop(app)

        // The switch brings the skipped loop back.
        app.buttons["transport.loop"].firstMatch.tap()
        XCTAssertTrue(eventually { self.field("loopEnabled", app) == "true" && self.field("loopRangeStart", app) == String(Int(self.bar)) }, current(app))
    }

    // MARK: The playhead

    /// A hand scrolls the bars away while the song plays: «К плейхеду» shows, and one tap brings the bars back to
    /// the playhead.
    @MainActor func testCatchPlayheadBringsTheBarsBackToThePlayhead() {
        let app = launch()
        wholeSong(app)
        let timeline = app.scrollViews["grid.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let capsule = app.buttons["grid.catch-playhead"]
        XCTAssertFalse(capsule.exists, "Nothing to catch while stopped")

        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(eventually { self.playing(app) })
        XCTAssertFalse(capsule.exists, "The bars follow the playhead: nothing to catch")
        for _ in 0..<3 { timeline.swipeLeft() }
        XCTAssertTrue(capsule.waitForExistence(timeout: 8), "The playhead is out of view: «К плейхеду» shows")
        XCTAssertTrue(capsule.isHittable)
        shoot("66-catch-playhead")
        capsule.tap()
        XCTAssertTrue(eventually(5) { !capsule.exists }, "The bars are back at the playhead")
        let playheadBar = app.buttons["grid.bar.\(Int(tick(app) / bar))"]
        XCTAssertTrue(eventually(5) {
            playheadBar.exists && playheadBar.frame.maxX >= timeline.frame.minX && playheadBar.frame.minX <= timeline.frame.maxX
        }, "The playhead's bar is in view: \(current(app))")
        stop(app)
        XCTAssertFalse(capsule.exists, "Stopped, there is nothing to catch")
    }

    // MARK: Undo in the transport

    /// Undo in the transport capsule undoes the last edit; touch and hold offers Redo. Its label is its own, so the
    /// header's Undo stays one button.
    @MainActor func testUndoInTheTransportCapsuleUndoesAndRedoes() {
        let app = launch()
        let undo = app.buttons["transport.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5) && undo.isHittable, "Undo sits in the transport capsule")
        XCTAssertEqual(undo.label, "Undo last edit")
        XCTAssertFalse(undo.isEnabled, "Nothing to undo in a fresh song")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Undo'")).count, 1, "The header's Undo is still the only \"Undo\"")

        app.buttons["Mixer"].firstMatch.tap()
        let mute = app.buttons["mixer.mute.0"]
        XCTAssertTrue(mute.waitForExistence(timeout: 10))
        mute.tap()
        XCTAssertTrue(eventually { (mute.value as? String) == "On" })
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(eventually { (mute.value as? String) == "Off" }, "The transport's Undo took the mute back")

        undo.press(forDuration: 1.0 * Host.pace)
        let redo = app.buttons["transport.redo"]
        XCTAssertTrue(redo.waitForExistence(timeout: 5), "Touch and hold offers Redo")
        redo.tap()
        XCTAssertTrue(eventually { (mute.value as? String) == "On" }, "Redo brought the mute back")
    }

    // MARK: The phone's mixer

    /// The phone's mixer is a list of rows: every track's mute, solo and pan in reach; «Снять все соло» clears every
    /// solo in one Undo; a channel's details open from its menu or a long press on its row, with the level's reset.
    @MainActor func testPhoneMixerRowsUnsoloAllAndChannelDetails() {
        let app = launch()
        app.buttons["Mixer"].firstMatch.tap()
        XCTAssertTrue(app.scrollViews["mixer.list"].waitForExistence(timeout: 10), "On the iPhone the mixer is a list")
        for index in 0..<2 {
            XCTAssertTrue(app.buttons["mixer.solo.\(index)"].isHittable, "mixer.solo.\(index) is in reach")
            XCTAssertTrue(app.sliders["mixer.pan.\(index)"].exists)
        }
        let master = app.buttons["mixer.master-menu"]
        XCTAssertTrue(master.isHittable, "The master row is first")
        XCTAssertLessThan(master.frame.minY, app.buttons["mixer.solo.0"].frame.minY, "above the tracks")

        // Unsolo all: dimmed until something is soloed, then every solo off in one Undo.
        let unsolo = app.buttons["mixer.unsolo-all"]
        XCTAssertTrue(unsolo.exists)
        XCTAssertFalse(unsolo.isEnabled, "Nothing is soloed")
        app.buttons["mixer.solo.0"].tap(); app.buttons["mixer.solo.1"].tap()
        XCTAssertTrue(eventually { (app.buttons["mixer.solo.1"].value as? String) == "On" })
        XCTAssertTrue(unsolo.isEnabled)
        unsolo.tap()
        XCTAssertTrue(eventually { (app.buttons["mixer.solo.0"].value as? String) == "Off" && (app.buttons["mixer.solo.1"].value as? String) == "Off" })
        app.buttons["transport.undo"].tap()
        XCTAssertTrue(eventually { (app.buttons["mixer.solo.0"].value as? String) == "On" && (app.buttons["mixer.solo.1"].value as? String) == "On" },
                      "One Undo brings both solos back")
        // The master's menu has it too.
        master.tap()
        let menuItem = app.buttons["mixer.master.unsolo-all"]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
        menuItem.tap()
        XCTAssertTrue(eventually { (app.buttons["mixer.solo.0"].value as? String) == "Off" })

        // Details from the track's menu, with the level's reset.
        app.buttons["mixer.track-menu.harmony"].tap()
        let details = app.buttons["mixer.track.details"]
        XCTAssertTrue(details.waitForExistence(timeout: 5), "The track's menu opens its details")
        details.tap()
        let reset = app.buttons["mixer.details.reset-level"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "The details show the level's reset")
        XCTAssertTrue(app.switches["mixer.details.mute"].exists && app.switches["mixer.details.solo"].exists)
        shoot("66-mixer-details")
        if reset.isEnabled { reset.tap() }
        XCTAssertTrue(eventually { app.buttons["mixer.reset.0"].label.hasPrefix("0.0 decibels") }, app.buttons["mixer.reset.0"].label)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(eventually(5) { !reset.exists }, "The popover closes")

        // A long press on a row's free space opens the same details.
        any(app, "mixer.strip.1").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.0 * Host.pace)
        XCTAssertTrue(app.buttons["mixer.details.reset-level"].waitForExistence(timeout: 5), "A long press on the row opens its details")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()

        // "Reset level and pan" in the track's menu (the double tap's reset as a menu item).
        app.buttons["mixer.track-menu.drums"].tap()
        let resetItem = app.buttons["mixer.track.reset"]
        XCTAssertTrue(resetItem.waitForExistence(timeout: 5))
        resetItem.tap()
        XCTAssertTrue(eventually { app.buttons["mixer.reset.1"].label.hasPrefix("0.0 decibels") }, app.buttons["mixer.reset.1"].label)
    }

    // MARK: Settings

    /// Settings › Transport has "Follow the playhead" and Settings › Comfort the haptics switch; both start on.
    @MainActor func testSettingsHaveTheFollowAndTheHapticsSwitches() {
        let app = launch()
        app.buttons["tools.more"].firstMatch.tap()
        let open = app.buttons["settings.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        for (identifier, name) in [("settings.follow-playhead", "Follow the playhead"), ("settings.haptics", "Haptics")] {
            let toggle = app.switches[identifier]
            for _ in 0..<12 { if toggle.exists && toggle.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(toggle.exists && toggle.isHittable, "\(name) is in Settings")
            XCTAssertEqual(toggle.value as? String, "1", "\(name) starts on")
            app.flip(toggle, in: app.sheetBand())
            XCTAssertTrue(eventually(5) { (toggle.value as? String) == "0" }, "\(name) turns off")
            app.flip(toggle, in: app.sheetBand())
            XCTAssertTrue(eventually(5) { (toggle.value as? String) == "1" }, "\(name) turns back on")
        }
    }
}
