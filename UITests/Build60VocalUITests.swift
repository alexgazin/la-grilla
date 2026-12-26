import XCTest

/// Build 60 · The vocal recording flow (architect B4, group A), with a synthetic voice instead of the
/// microphone (`--mic-fixture=sung-a`) on wired headphones: three loop passes become three takes, the
/// comp takes phrase 2 from take 2, a punch-in adds a take to the same bars, then the Pop preset, a
/// room send and live tuning on the track. Group H's pitch graph and harmonies have their own suites.
final class Build60VocalUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 500 }

    @MainActor private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--screen", "audio-tracks", "--audio-fixture=take", "--mic-fixture=sung-a", "--route-fixture=wired"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.navigationBars["Audio tracks"].waitForExistence(timeout: 20))
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication) {
        let element = any(app, identifier)
        // 84: a row of the list below the screen does not exist yet (the bars' steppers push the track down), and one above it
        // is gone again: look further down, then back up.
        if !element.waitForExistence(timeout: 8) { app.reach(element, in: app.sheetBand()) }
        if !element.exists { scrollBack(to: element, in: app) }
        XCTAssertTrue(element.waitForExistence(timeout: 5), identifier)
        app.reach(element, in: app.sheetBand())
        element.tap()
    }

    /// Back up the list by slow drags: a fling at its top would close the sheet.
    @MainActor private func scrollBack(to element: XCUIElement, in app: XCUIApplication) {
        let band = app.sheetBand(), origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<12 {
            if element.exists { break }
            origin.withOffset(CGVector(dx: 12, dy: band.lowerBound + 40))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 12, dy: band.upperBound - 60)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    /// The recording card at the top of the list, unfolded.
    @MainActor private func openTheCard(_ app: XCUIApplication) {
        let how = any(app, "audio.how")
        if !how.waitForExistence(timeout: 3) { scrollBack(to: how, in: app) }
        if !any(app, "audio.mode.0").exists { tap("audio.how", in: app) }
    }

    /// The recording card: `mode` (0 one take, 1 loop takes, 2 punch-in) over bars `from`–`to`.
    @MainActor private func choose(mode: Int, from: Int, to: Int, in app: XCUIApplication) {
        openTheCard(app)
        tap("audio.mode.\(mode)", in: app)
        tap("audio.punch.range", in: app)
        app.buttons["Custom…"].tap()
        let first = app.steppers["audio.punch.from"], last = app.steppers["audio.punch.to"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        for _ in 0..<12 { guard Int(first.value as? String ?? "") ?? 0 > from else { break }; first.buttons.element(boundBy: 0).tap() }
        for _ in 0..<12 { guard Int(first.value as? String ?? "") ?? 0 < from else { break }; first.buttons.element(boundBy: 1).tap() }
        for _ in 0..<12 { guard Int(last.value as? String ?? "") ?? 0 > to else { break }; last.buttons.element(boundBy: 0).tap() }
        for _ in 0..<12 { guard Int(last.value as? String ?? "") ?? 0 < to else { break }; last.buttons.element(boundBy: 1).tap() }
    }

    /// Loop passes over bars 1–2, stopped once the fourth has begun. Returns how many takes the stack has: three at least; one more
    /// for every four seconds between the look at the number and the tap on Stop.
    @MainActor private func recordPasses(_ app: XCUIApplication) -> Int {
        choose(mode: 1, from: 1, to: 2, in: app)
        tap("audio.record.0", in: app)
        let number = any(app, "audio.take-number")
        XCTAssertTrue(number.waitForExistence(timeout: 40), "Loop takes count the passes")
        XCTAssertTrue(eventually(60) { number.label.contains("4") }, "The fourth pass begins")
        tap("audio.stop", in: app)
        XCTAssertTrue(any(app, "audio.after-take").waitForExistence(timeout: 30), "The take is saved")
        showTheStack(app)
        return takes(app)
    }

    /// 84: under the unfolded recording card the takes of the track lie below the screen, where the list has no row yet.
    @MainActor private func showTheStack(_ app: XCUIApplication) {
        let stack = any(app, "audio.stack.0.0")
        app.reach(stack, in: app.sheetBand())
        XCTAssertTrue(stack.waitForExistence(timeout: 10), "The passes are a stack of takes")
    }

    /// The number in the stack's label ("… 3 takes …").
    @MainActor private func takes(_ app: XCUIApplication) -> Int {
        let words = any(app, "audio.stack.0.0").label.split { !$0.isLetter && !$0.isNumber }
        guard let place = words.firstIndex(of: "takes"), place > 0 else { return 0 }
        return Int(words[place - 1]) ?? 0
    }

    @MainActor func testLoopPassesBecomeTakesAndComp() {
        let app = launch()
        let count = recordPasses(app)
        XCTAssertGreaterThanOrEqual(count, 3, any(app, "audio.stack.0.0").label)
        tap("audio.takes.0", in: app)
        let lane = any(app, "audio.comp.take.2")
        XCTAssertTrue(lane.waitForExistence(timeout: 10))
        app.reach(lane, in: app.sheetBand())
        lane.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: lane.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(eventually { (self.any(app, "audio.comp.phrase.1").value as? String) == "take 2 of \(count)" }, "Phrase 2 plays take 2")
        XCTAssertTrue(eventually { (self.any(app, "audio.comp.phrase.0").value as? String) == "take \(count) of \(count)" }, "Phrase 1 keeps the newest pass")
    }

    @MainActor func testPunchInAddsATakeToTheGroup() {
        let app = launch()
        let count = recordPasses(app)
        choose(mode: 2, from: 2, to: 2, in: app)
        tap("audio.record.0", in: app)
        XCTAssertTrue(eventually(60) { self.any(app, "audio.after-take").exists && !self.any(app, "audio.stop").exists }, "The punch stops on its own")
        showTheStack(app)
        XCTAssertTrue(eventually(10) { self.takes(app) == count + 1 }, "\(count) takes before; now: \(any(app, "audio.stack.0.0").label)")
    }

    @MainActor func testPresetRoomAndTuneOnTheTrack() {
        let app = launch()
        tap("audio.fx.0", in: app)
        tap("fx.preset.pop", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(eventually { (self.any(app, "audio.fx.0").value as? String) == "Pop" }, "The Pop preset")
        let room = app.sliders["audio.room.0"].firstMatch
        app.reach(room, in: app.sheetBand())
        // Not `adjust(toNormalizedSliderPosition:)`: it lets go at full speed, and the slider of iOS 26 runs on (39, 58, 42, 58 % for 50).
        func half() -> Bool { (45...55).contains(Int((room.value as? String ?? "").filter(\.isNumber)) ?? 0) }
        for _ in 0..<4 { if half() { break }; room.slide(to: 0.5); _ = eventually(3, half) }
        XCTAssertTrue(eventually(10, half), "Half the room: \(room.value ?? "-")")
        openTheCard(app)
        app.flip(any(app, "audio.live-tune"), in: app.sheetBand())
        XCTAssertTrue(eventually { (self.any(app, "audio.live-tune").value as? String) == "1" }, "Live tuning on")
        app.reach(any(app, "audio.live-tune.hear"), in: app.sheetBand())
        XCTAssertEqual(any(app, "audio.live-tune.hear").value as? String, "1", "Once tuning is on, Hear with tuning starts on (BUILD60.md §3)")
        app.reach(any(app, "audio.vocal.0"), in: app.sheetBand())
        XCTAssertTrue(eventually { (self.any(app, "audio.vocal.0").value as? String ?? "").hasPrefix("tuning") }, "The vocal studio row shows the tuning")
    }
}
