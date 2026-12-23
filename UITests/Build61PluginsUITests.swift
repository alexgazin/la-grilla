import XCTest

/// Build 61 · AUv3 instruments live (BUILD61_DESIGN §3.9, group U): putting Apple's AUSampler on a track from the
/// browser, the plug-in screen whose keyboard pushes the plug-in's view up instead of covering it, the latency detail,
/// a plug-in missing on this iPhone (the studio banner, "Sound · stand-in" in the Mixer), a crash and Restart, and
/// "Keep the plugin's sound in the song" going out of date after a note edit. `--auv3-fixture` (Build61Launch):
/// `apple-sampler` shows the plug-in entries; `missing` puts "Model D" (Moog, not installed) on the first track;
/// `crash` and `latency-42ms` put AUSampler there (one reported crash; 42 ms of plug-in latency). Test 7 of the design
/// (export equals live within ±0.5 dB) runs on macOS CI as `Tools/AUHostCheck`, not here.
final class Build61PluginsUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 400 }

    @MainActor private func launch(_ fixture: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--pack-source=none",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--screen", "grid", "--auv3-fixture=\(fixture)"]
        app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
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

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func trackSound(_ app: XCUIApplication, _ role: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sound.track.\(role).")).firstMatch
    }

    /// Mixer → the first track's Sound (the fixtures put their plug-in on the first track, the harmony).
    @MainActor private func openSound(_ app: XCUIApplication, role: String = "harmony") {
        app.buttons["Mixer"].tap()
        let sound = trackSound(app, role)
        XCTAssertTrue(sound.waitForExistence(timeout: 10)); sound.tap()
        XCTAssertTrue(app.navigationBars["Sound"].waitForExistence(timeout: 10))
    }

    /// Sound → AUv3 plugins → AUSampler → Use.
    @MainActor private func useSampler(_ app: XCUIApplication) {
        let card = app.buttons["sound.banks"]
        XCTAssertTrue(card.waitForExistence(timeout: 10)); card.tap()
        let tile = app.buttons["sound-bank.family.plugins"]
        reveal(tile, in: app)
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "The browser offers the AUv3 family")
        tile.tap()
        let sampler = app.buttons["sound-bank.row.plugin.aumu-samp-appl"]
        XCTAssertTrue(sampler.waitForExistence(timeout: 15), "Apple's AUSampler is an instrument unit on every simulator")
        sampler.tap()
        let use = app.buttons["sound-bank.apply"]
        XCTAssertTrue(use.waitForExistence(timeout: 5) && use.isHittable, "Use floats on the bottom bar")
        use.tap()
    }

    // 1
    @MainActor func testAssignLivePlugin() {
        let app = launch("apple-sampler")
        openSound(app)
        useSampler(app)
        let card = app.buttons["sound.banks"]
        XCTAssertTrue(eventually(20) { (card.value as? String)?.contains("AUSampler") == true }, "The track's card names the plug-in: \(String(describing: card.value))")
        XCTAssertTrue(app.buttons["sound.plugin.open"].exists && app.buttons["sound.plugin.remove"].exists)
        XCTAssertTrue(any(app, "sound.plugin.latency").exists, "The latency line sits on the card")
        shoot("61-plugin-assigned")
        app.buttons["sound.plugin.remove"].tap()
        XCTAssertTrue(eventually { !app.buttons["sound.plugin.open"].exists }, "Remove plugin brings the built-in sound back")
    }

    // 2
    @MainActor func testPluginScreenKeyboardDoesNotCover() {
        let app = launch("latency-42ms")
        openSound(app)
        let open = app.buttons["sound.plugin.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 20)); open.tap()
        let keyboard = any(app, "plugin.keyboard")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 20), "The keyboard is on by default")
        let content = [any(app, "plugin.view"), any(app, "plugin.no-screen"), any(app, "plugin.loading")]
        XCTAssertTrue(eventually(20) { content.contains { $0.exists } }, "The plug-in's view, or its no-screen line, is above the keyboard")
        let shown = content.first { $0.exists }!
        XCTAssertLessThanOrEqual(shown.frame.maxY, keyboard.frame.minY + 0.5, "The keyboard pushes the plug-in's view up instead of covering it")
        shoot("61-plugin-screen")
        app.buttons["plugin.keys"].tap()
        XCTAssertTrue(eventually { !keyboard.exists }, "The keyboard switch hides the keyboard")
        app.buttons["plugin.close"].tap()
        XCTAssertTrue(app.navigationBars["Sound"].waitForExistence(timeout: 10))
    }

    // 3
    @MainActor func testLatencyDetail() {
        let app = launch("latency-42ms")
        openSound(app)
        let open = app.buttons["sound.plugin.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 20)); open.tap()
        let line = app.buttons["plugin.latency"]
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        XCTAssertTrue(line.label.contains("42"), "The line says the plug-in's latency: \(line.label)")
        line.tap()
        let detail = any(app, "plugin.latency.detail")
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Plugin 42 ms'")).firstMatch.exists, "Plugin 42 ms + iPhone audio …")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'The plugin adds'")).firstMatch.exists, "Over 40 ms warns about live playing")
        shoot("61-plugin-latency")
    }

    // 4
    @MainActor func testMissingPlugin() {
        let app = launch("missing")
        let banner = any(app, "studio.plugin-missing")
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "The studio says Model D isn't installed")
        XCTAssertTrue(app.buttons["studio.plugin-missing.store"].exists && app.buttons["studio.plugin-missing.later"].exists)
        shoot("61-plugin-missing")
        app.buttons["Mixer"].tap()
        let slot = trackSound(app, "harmony")
        XCTAssertTrue(slot.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually { (slot.value as? String)?.hasPrefix("Sound · stand-in") == true }, "The Mixer's sound slot says the stand-in plays: \(String(describing: slot.value))")
        app.buttons["studio.plugin-missing.later"].tap()
        XCTAssertTrue(eventually { !banner.exists }, "Not now hides the banner")
    }

    // 5
    @MainActor func testCrashRestart() {
        let app = launch("crash")
        let banner = any(app, "studio.plugin-crashed")
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "The studio says the plug-in stopped responding")
        shoot("61-plugin-crashed")
        let restart = app.buttons["studio.plugin-crashed.restart"]
        XCTAssertTrue(restart.exists); restart.tap()
        XCTAssertTrue(eventually(15) { !banner.exists }, "Restart brings a fresh instance and the banner goes")
    }

    // 6
    @MainActor func testFreeze() {
        let app = launch("apple-sampler")
        // A melody with one note, played by AUSampler.
        let notes = app.buttons["notes.open"]
        XCTAssertTrue(notes.waitForExistence(timeout: 15)); notes.tap()
        XCTAssertTrue(app.navigationBars["Piano roll"].waitForExistence(timeout: 8))
        app.buttons["notes.add"].tap()
        app.sheetClose("pianoroll").tap()
        openSound(app, role: "melody")
        useSampler(app)
        let freeze = app.switches["sound.plugin.freeze"]
        XCTAssertTrue(freeze.waitForExistence(timeout: 20))
        app.flip(freeze, in: app.sheetBand())
        XCTAssertTrue(eventually(120) { (freeze.value as? String) == "1" && !any(app, "sound.plugin.freeze.progress").exists }, "The plug-in's sound is kept in the song")
        XCTAssertFalse(app.buttons["sound.plugin.freeze.refresh"].exists, "A fresh frozen sound is current")
        app.buttons["sound.cancel"].tap()
        // A note edit makes the frozen sound out of date.
        app.buttons["Grid"].firstMatch.tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 15)); notes.tap()
        XCTAssertTrue(app.navigationBars["Piano roll"].waitForExistence(timeout: 8))
        app.buttons["notes.add"].tap()
        app.sheetClose("pianoroll").tap()
        openSound(app, role: "melody")
        let refresh = app.buttons["sound.plugin.freeze.refresh"]
        reveal(refresh, in: app)
        XCTAssertTrue(refresh.waitForExistence(timeout: 10), "The sound is out of date after edits · Update")
        shoot("61-plugin-freeze-stale")
    }
}
