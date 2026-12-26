import XCTest

/// 60 · The latency lab (design §4 and §16, group L). `--latency-fixture` stands in for the microphone
/// and the loop (`speaker-23`, `noisy`, `silent`, `spread`, `mic-denied`, `xruns` or a number of ms);
/// `--route-fixture` and `--route-bluetooth` (59) name the output.
final class Build60LatencyUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }

    @MainActor private func launch(_ screen: String?, _ extra: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
        app.keepLogQuiet(); app.launch()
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

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Scrolls the open sheet until `element` can be tapped, clear of the home-indicator strip.
    @MainActor private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 { if element.exists && element.isHittable { break }; app.swipeUp() }
        app.reach(element, in: app.sheetBand())
        XCTAssertTrue(element.isHittable, element.identifier)
    }

    /// Settings › Timing › Latency check.
    @MainActor private func openLab(_ extra: [String]) -> XCUIApplication {
        let app = launch("settings", extra)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let row = any(app, "settings.latency.lab")
        reach(row, in: app)
        row.tap()
        XCTAssertTrue(any(app, "latency.route").waitForExistence(timeout: 10), "the lab opens")
        return app
    }

    @MainActor private func measure(_ app: XCUIApplication) {
        let start = app.buttons["latency.start"]
        reach(start, in: app)
        XCTAssertTrue(start.isEnabled)
        start.tap()
    }

    @MainActor private func isOn(_ toggle: XCUIElement) -> Bool { (toggle.value as? String) == "1" }

    // 1
    @MainActor func testMeasureSaves() {
        // From Jam: the route badge is a button that opens the lab.
        let app = launch("jam", ["--latency-fixture=speaker-23"])
        let badge = app.buttons["jam.route"]
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reach(badge, in: app.studioBand(), x: 8), "clear of the floating header and console")
        badge.tap()
        XCTAssertTrue(any(app, "latency.route").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "latency.route").label.contains("typical"), "nothing measured yet")
        measure(app)
        XCTAssertTrue(any(app, "latency.progress").waitForExistence(timeout: 5), "the ring counts the clicks")
        let result = app.staticTexts["latency.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("23 ms"), result.label)
        XCTAssertTrue(app.staticTexts["latency.spread"].label.contains("8 clicks"))
        XCTAssertTrue(app.staticTexts["latency.system"].label.contains("iOS says 19 ms"))
        XCTAssertTrue(any(app, "latency.saved.speaker").waitForExistence(timeout: 5), "saved for the speaker")
        XCTAssertTrue(eventually { !self.any(app, "latency.route").label.contains("typical") }, "the route shows the measured value")
        // Verify: three clicks through the take path land on the grid.
        let verify = app.buttons["latency.verify"]
        reach(verify, in: app)
        verify.tap()
        XCTAssertTrue(eventually { self.any(app, "latency.verify.result").label.contains("within") })
        shoot("60-latency-saved")
        // Back in Jam the badge shows the measured value.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.sheetClose("settings").tap()
        XCTAssertTrue(eventually { badge.exists && badge.label.contains("23 ms") }, badge.label)
    }

    // 2
    @MainActor func testBluetooth() {
        let app = openLab(["--route-fixture=bluetooth", "--latency-fixture=speaker-23"])
        XCTAssertTrue(any(app, "latency.bluetooth").exists, "Bluetooth is explained")
        XCTAssertTrue(any(app, "latency.bluetooth").label.contains("150"))
        let start = app.buttons["latency.start"]
        reach(start, in: app)
        XCTAssertFalse(start.isEnabled, "no measurement on Bluetooth")
        XCTAssertTrue(any(app, "latency.tap").exists, "tapping it in by hand stays available")
        shoot("60-latency-bluetooth")
    }

    // 3
    @MainActor func testErrorsNotSaved() {
        for failure in ["noisy", "silent", "spread"] {
            let app = openLab(["--latency-fixture=\(failure)"])
            measure(app)
            XCTAssertTrue(any(app, "latency.error.\(failure)").waitForExistence(timeout: 15), failure)
            if failure == "spread" { XCTAssertTrue(any(app, "latency.error.spread").label.contains("±7 ms")) }
            let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'latency.saved.'"))
            XCTAssertEqual(saved.count, 0, "\(failure): nothing is saved")
            XCTAssertFalse(app.staticTexts["latency.result"].exists)
            if failure == "noisy" { shoot("60-latency-noisy") }
            app.terminate()
        }
    }

    // 4
    @MainActor func testMicDenied() {
        let app = openLab(["--latency-fixture=mic-denied"])
        measure(app)
        XCTAssertTrue(any(app, "latency.error.mic").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "latency.error.mic").label.contains("microphone"))
    }

    // 5
    @MainActor func testTouchToSound() {
        let app = openLab(["--latency-fixture=speaker-23"])
        let pad = any(app, "latency.touch.pad")
        reach(pad, in: app)
        for _ in 0..<16 { pad.tap() }
        let result = app.staticTexts["latency.touch.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.contains("ms"), result.label)
        shoot("60-latency-touch")
    }

    // 6
    @MainActor func testLowLatencyFallback() {
        let app = openLab(["--latency-fixture=xruns"])
        let toggle = app.switches["latency.low-mode"]
        reach(toggle, in: app)
        XCTAssertFalse(isOn(toggle), "off by default")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if !eventually(3, { self.isOn(toggle) || self.any(app, "latency.fallback").exists }) {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        }
        XCTAssertTrue(any(app, "latency.fallback").waitForExistence(timeout: 10), "the iPhone couldn't keep up")
        XCTAssertTrue(eventually { !self.isOn(toggle) }, "the switch is off again")
        shoot("60-latency-fallback")
    }

    // 7
    @MainActor func testRouteWarningOpensLab() {
        let app = launch("jam", ["--route-bluetooth"])
        app.buttons["Record drums"].tap()
        let alert = app.alerts["Record over this route?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(alert.buttons["Calibrate"].exists, "Calibrate became Check latency")
        alert.buttons["Check latency"].firstMatch.tap()
        XCTAssertTrue(any(app, "latency.route").waitForExistence(timeout: 10), "the lab opens on its route")
        XCTAssertTrue(any(app, "latency.bluetooth").exists)
    }

    // 8
    @MainActor func testTapFallbackKept() {
        let app = openLab([])
        let tap = app.buttons["latency.tap"]
        reach(tap, in: app)
        tap.tap()
        let start = app.buttons["settings.latency.start"]
        reach(start, in: app)
        start.tap()
        XCTAssertTrue(app.buttons["settings.latency.tap"].waitForExistence(timeout: 5), "the old tap calibration still runs")
    }
}
