import XCTest

/// Build 58 · Instruments: the handpan sound in the scale picker, touch strength on the Jam map,
/// the sound bank's recordings, models and synths with badges, and the studio recording offer.
/// The studio rows need the LGS2 kernel (group A); without it they are hidden and those checks are
/// skipped, not failed. 59: the bank is the instrument browser; rows are `sound-bank.row.<id>`
/// inside their family page (keys, world, synths, guitars).
final class Build58SoundUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString,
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

    @MainActor private func openScalePicker(_ app: XCUIApplication) {
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10)); more.tap()
        let item = app.buttons["tools.scale"]
        XCTAssertTrue(item.waitForExistence(timeout: 5)); item.tap()
        XCTAssertTrue(app.buttons["scale.done"].waitForExistence(timeout: 10))
    }

    @MainActor private func closeScalePicker(_ app: XCUIApplication) {
        app.buttons["scale.done"].tap()
        XCTAssertTrue(eventually { !app.buttons["scale.done"].exists }, "The picker closes")
    }

    @MainActor private func pickKurd(_ app: XCUIApplication) {
        let kurd = app.buttons["scale.kind.kurd"]
        // Kurd heads the handpan rows: after the list was scrolled down to the handpan-sound switch
        // below them, the (lazy) row is gone above the top, so look back up for it first.
        for _ in 0..<6 { if kurd.waitForExistence(timeout: 1) { break }; dragDown(app) }
        XCTAssertTrue(kurd.waitForExistence(timeout: 10))
        // Up or down: the row may sit under the navigation bar or at the bottom edge.
        XCTAssertTrue(app.reach(kurd, in: app.sheetBand()), "Kurd can be tapped")
        kurd.tap()
    }

    /// 59: a family page of the instrument browser, from its home or from another family page.
    /// The home is the only browser page with the search field. Its family grid is lazy (a tile exists
    /// only near the screen) and keeps its scroll position, so look below first, then above.
    @MainActor private func openFamily(_ app: XCUIApplication, _ family: String) {
        let search = app.searchFields.firstMatch
        // 63: the browser may still be sliding in; only a family page (no search field once settled) goes back.
        // Tapping back too early popped the browser itself and the home was never found.
        if !search.waitForExistence(timeout: 3), app.navigationBars.buttons.count > 0 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 10), "The browser's home")
        let tile = app.buttons["sound-bank.family.\(family)"]
        for _ in 0..<8 { if tile.exists && tile.isHittable { break }; app.swipeUp() }
        for _ in 0..<8 { if tile.exists && tile.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "The \(family) family")
        tile.tap()
    }

    /// Scrolls the open sheet back towards its top with a slow drag that cannot fling past it.
    @MainActor private func dragDown(_ app: XCUIApplication) {
        let band = app.sheetBand(), origin = app.coordinate(withNormalizedOffset: .zero)
        let height = band.upperBound - band.lowerBound
        origin.withOffset(CGVector(dx: 12, dy: band.lowerBound + height * 0.2))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 12, dy: band.lowerBound + height * 0.8)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Flips the handpan-sound switch by its knob: a tap on the row's title does not flip a SwiftUI
    /// toggle. The row is brought clear of the home-indicator strip first.
    @MainActor private func flip(_ toggle: XCUIElement, in app: XCUIApplication) {
        app.reach(toggle, in: app.sheetBand())
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor private func harmonySound(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sound.track.harmony.'")).firstMatch
    }

    @MainActor private func undo(_ app: XCUIApplication) {
        let button = app.buttons["Undo"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { button.isEnabled }, "Something to undo")
        button.tap()
    }

    // MARK: Р7 · The handpan sound follows the first handpan tuning

    @MainActor func testTheFirstHandpanTuningPutsTheHandpanSoundOnTheMapTrack() {
        let app = launch()
        openScalePicker(app)
        let toggle = app.switches["scale.handpan-sound"]
        reveal(toggle, in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Handpan sound on the melody sits under the handpan tunings")
        XCTAssertEqual(toggle.value as? String, "1", "On by default")
        pickKurd(app)
        reveal(toggle, in: app)
        XCTAssertTrue(eventually(30) { toggle.value as? String == "1" && toggle.isEnabled }, "The handpan sound is prepared and applied")
        shoot("58-scale-handpan-sound")
        closeScalePicker(app)

        app.buttons["Mixer"].tap()
        let harmony = harmonySound(app)
        XCTAssertTrue(harmony.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually(30) { harmony.value as? String == "Handpan" }, "The demo's map track (its chords) plays the handpan: \(String(describing: harmony.value))")

        // Off puts the track back on its own sound, in one edit.
        app.buttons["Grid"].firstMatch.tap()
        openScalePicker(app)
        reveal(toggle, in: app)
        flip(toggle, in: app)
        XCTAssertTrue(eventually { toggle.value as? String == "0" })
        closeScalePicker(app)
        app.buttons["Mixer"].tap()
        XCTAssertTrue(eventually { harmony.value as? String != "Handpan" }, "Off removes the handpan sound")
        undo(app)
        XCTAssertTrue(eventually { harmony.value as? String == "Handpan" }, "One Undo brings it back")
    }

    // MARK: Р7 · Touch strength on the Jam map

    @MainActor func testTouchStrengthMakesTheCentreLouderThanTheRim() {
        let app = launch()
        openScalePicker(app)
        pickKurd(app)
        closeScalePicker(app)
        app.buttons["Jam"].tap()
        let segment = app.buttons["jam.surface.2"]
        XCTAssertTrue(segment.waitForExistence(timeout: 10)); segment.tap()
        let map = any(app, "handpan.map"), field = any(app, "handpan.tone.1")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // A button-style Toggle reads as a switch on iOS 26: the footer's toggles are found by identifier.
        let strength = any(app, "jam.scale.touch-strength")
        XCTAssertTrue(strength.waitForExistence(timeout: 5), "Touch strength sits in the footer next to Chord tones")
        XCTAssertTrue(any(app, "jam.scale.chord-tones").exists)
        XCTAssertTrue(map.exists, "The map keeps its own identifier inside the scale surface")
        // 58-LG: the footer sits just above the floating console; keep it clear of it.
        XCTAssertTrue(app.reach(strength, in: app.studioBand(), x: 8))

        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(eventually { Int(map.value as? String ?? "") ?? 0 >= 100 }, "The centre plays about 112: \(String(describing: map.value))")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        XCTAssertTrue(eventually { (Int(map.value as? String ?? "") ?? 127) <= 60 }, "The rim plays about 44: \(String(describing: map.value))")
        shoot("58-jam-touch-strength")

        strength.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        XCTAssertTrue(eventually { map.value as? String == "100" }, "Off, every hit is 100 as in 57")
        strength.tap()
    }

    // MARK: Р8 · The sound bank: Recorded · Modeled on this iPhone · Synth

    @MainActor func testSoundBankSectionsCarryBadges() throws {
        let app = launch("jam")
        app.buttons["Mixer"].tap()
        let harmony = harmonySound(app)
        XCTAssertTrue(harmony.waitForExistence(timeout: 10)); harmony.tap()
        app.buttons["sound.banks"].tap()
        openFamily(app, "keys")
        let piano = app.buttons["sound-bank.row.piano"]
        XCTAssertTrue(piano.waitForExistence(timeout: 10), "The v1 piano is a recording")
        XCTAssertTrue(piano.label.contains("Recording ·"), piano.label)
        XCTAssertTrue(app.navigationBars["Keys"].exists, "Recordings sit in their family")
        openFamily(app, "world")
        let handpan = app.buttons["sound-bank.row.handpan"]
        reveal(handpan, in: app)
        XCTAssertTrue(handpan.waitForExistence(timeout: 5), "The handpan is modeled on this iPhone")
        XCTAssertTrue(handpan.label.contains("Model · 0 MB"), handpan.label)
        openFamily(app, "synth")
        let sub = app.buttons["sound-bank.row.synth-808-sub"]
        reveal(sub, in: app)
        XCTAssertTrue(sub.waitForExistence(timeout: 5))
        XCTAssertTrue(sub.label.contains("Synth · 0 MB"), sub.label)
        shoot("58-sound-bank-sections")

        openFamily(app, "keys")
        let studio = app.buttons["sound-bank.row.piano-v2"]
        try XCTSkipUnless(studio.waitForExistence(timeout: 3), "The studio piano needs the LGS2 kernel (group A)")
        XCTAssertTrue(studio.label.contains("3 layers"), studio.label)
        openFamily(app, "guitar")
        XCTAssertTrue(app.buttons["sound-bank.row.steel-guitar"].waitForExistence(timeout: 5))
    }

    // MARK: Р8 · A studio recording is available

    @MainActor func testTheStudioPianoOfferIsOneUndo() throws {
        let app = launch("jam")
        app.buttons["Mixer"].tap()
        let harmony = harmonySound(app)
        XCTAssertTrue(harmony.waitForExistence(timeout: 10)); harmony.tap()
        app.buttons["sound.banks"].tap()
        openFamily(app, "keys")
        let piano = app.buttons["sound-bank.row.piano"]
        XCTAssertTrue(piano.waitForExistence(timeout: 10)); piano.tap()
        // 58: Apply floats on the sheet's glass bar; the picker's Cancel is found by its identifier,
        // wherever the glass toolbar groups it.
        let use = app.buttons["sound-bank.apply"]
        XCTAssertTrue(use.isHittable, "Apply stays on the floating bar")
        XCTAssertTrue(use.label.hasPrefix("Apply"), "One verb in the Sound sheet: \(use.label)")
        use.tap()
        let cancel = app.buttons["sound.cancel"]
        // 63: an Apply that lands closes the whole Sound sheet (a toast names the track and its instrument).
        XCTAssertTrue(eventually(20) { !use.exists && !cancel.exists }, "Apply closes the track's Sound")
        XCTAssertTrue(eventually { harmony.value as? String == "Acoustic piano" })

        harmony.tap()
        let badge = any(app, "sound.badge")
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "The current sound has its badge")
        // After IPA 61: Apply sound no longer puts the old palette back over the instrument.
        // 63: with no palette chosen the button is Done: it keeps the instrument and closes the sheet.
        XCTAssertTrue(eventually { app.buttons["sound.apply"].label == "Done" }, "No palette is chosen while the instrument plays")
        XCTAssertTrue(any(app, "sound.palette-replaces").exists, "The sheet says a palette would replace the instrument")
        XCTAssertTrue(app.buttons["sound.apply"].isHittable, "Apply sound floats on the sheet's glass bar")
        let upgrade = app.buttons["sound.upgrade"]
        try XCTSkipUnless(upgrade.waitForExistence(timeout: 3), "The studio piano needs the LGS2 kernel (group A)")
        XCTAssertTrue(app.buttons["sound.upgrade.listen"].exists, "Listen sits next to Update")
        shoot("58-studio-upgrade-offer")
        upgrade.tap()
        XCTAssertTrue(eventually(30) { !app.buttons["sound.upgrade"].exists }, "The offer goes once the studio piano plays")
        XCTAssertTrue(eventually { badge.label.contains("3 layers") }, badge.label)
        cancel.tap()
        XCTAssertTrue(eventually { harmony.value as? String == "Studio piano" })
        undo(app)
        XCTAssertTrue(eventually { harmony.value as? String == "Acoustic piano" }, "One Undo returns to the previous piano")
    }

    // MARK: Р8 · The bundled recordings decode on the device as the manifest says

    @MainActor func testStudioRecordingsDecodeToTheirManifestFrames() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--audio-runtime-qa", "--audio-runtime-studio-sounds", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        let result = app.staticTexts["audio.runtime.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'PASS' OR label == 'FAIL'"), object: result)
        // 84: an hour of recordings, decoded twice (into the banks, and to look where the notes start).
        let status = XCTWaiter.wait(for: [done], timeout: 180)
        let details = app.staticTexts["audio.runtime.details"].label
        let report = XCTAttachment(string: details); report.name = "58-studio-sounds-decode"; report.lifetime = .keepAlways; add(report)
        XCTAssertEqual(status, .completed, details); XCTAssertEqual(result.label, "PASS", details)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(details.utf8)) as? [String: Any])
        let sounds = try XCTUnwrap(json["sounds"] as? [String: [String: Any]])
        for id in ["piano-v2", "steel-guitar"] {
            let sound = try XCTUnwrap(sounds[id], id)
            XCTAssertEqual(sound["framesMatch"] as? Bool, true, "\(id): \(sound)")
            XCTAssertEqual(sound["layers"] as? Int, 3)
            if json["kernelSupportsLGS2"] as? Bool == true { XCTAssertEqual(sound["bankBuilt"] as? Bool, true, id) }
        }
        // 84: every bundled recording of the library opens. Until 83 all 92 failed here and only the report said so.
        let library = try XCTUnwrap(json["library"] as? [String: [String: Any]])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(json["libraryExpected"] as? Int), 92)
        XCTAssertEqual(library.count, json["libraryExpected"] as? Int)
        for (id, sound) in library.sorted(by: { $0.key < $1.key }) {
            XCTAssertNil(sound["error"], "\(id): \(sound)")
            XCTAssertEqual(sound["lite"] as? Bool, false, "\(id): \(sound)")
            XCTAssertGreaterThanOrEqual(sound["onsets"] as? Double ?? 0, 0.9, "The notes of \(id) start where its table says: \(sound)")
        }
    }
}
