import XCTest

/// Build 59 · Sound packs with the generated local fixture (`--pack-source=fixture` /
/// `fixture-pause`, `--pack-fixture=…`). Never touches the network. The full cycle: download with
/// growing progress, pause, resume, install, remove; damaged → repair; damaged files and a dropped
/// connection retry; no room; cellular; offline; an update; the first-run card.
final class Build59PacksUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    /// Opens the packs sheet straight away (`--sheet soundPacks`) with the intro card dismissed.
    @MainActor private func launch(source: String? = "fixture-pause", fixture: String? = nil, intro: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        var arguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                         "--sheet", "soundPacks", "-packs.intro.dismissed", intro ? "NO" : "YES"]
        if let source { arguments.append("--pack-source=" + source) }
        if let fixture { arguments.append("--pack-fixture=" + fixture) }
        app.launchArguments = arguments
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["packs.close"].waitForExistence(timeout: 30), "The sound packs sheet opens")
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 20, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// The fixture row's spoken label: "Fixture, <state line>".
    @MainActor private func row(_ app: XCUIApplication, _ id: String = "fixture") -> String {
        let element = app.buttons["packs.row." + id]
        return element.exists ? element.label : ""
    }

    @MainActor private func percent(_ text: String) -> Int {
        let digits = text.split(whereSeparator: { character in !character.isNumber }).first.map(String.init) ?? ""
        return Int(digits) ?? -1
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    /// A button of a system dialog (action sheet or alert): by its identifier, else by its title, since
    /// SwiftUI may not hand a dialog button its identifier. The row behind the dialog can carry the
    /// same title or identifier (`packs.cellular.allow`, "Remove pack"), so take the one that is hittable.
    @MainActor private func dialogButton(_ app: XCUIApplication, _ identifier: String, _ title: String, timeout: TimeInterval = 10) -> XCUIElement {
        let byID = app.buttons.matching(NSPredicate(format: "identifier == %@", identifier))
        let byTitle = app.buttons.matching(NSPredicate(format: "label == %@", title))
        var found: XCUIElement?
        _ = eventually(timeout) {
            found = (byID.allElementsBoundByIndex + byTitle.allElementsBoundByIndex).last { button in button.exists && button.isHittable }
            return found != nil
        }
        return found ?? byID.firstMatch
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func startDownload(_ app: XCUIApplication) {
        let download = app.buttons["packs.download.fixture"]
        XCTAssertTrue(download.waitForExistence(timeout: 15), "The fixture pack is offered")
        XCTAssertTrue(row(app).contains("Download"), row(app))
        download.tap()
    }

    // MARK: The full cycle

    /// Download (progress grows) → pause → resume → installed → detail → remove → offered again.
    @MainActor func testDownloadPauseResumeInstallRemove() {
        let app = launch(source: "fixture-pause", fixture: "slow")
        startDownload(app)
        let pause = app.buttons["packs.pause.fixture"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "A pausable source shows Pause while downloading")
        let first = percent(pause.value as? String ?? "")
        XCTAssertTrue(eventually { self.percent(pause.value as? String ?? "") > first }, "The progress value grows")
        XCTAssertTrue(row(app).contains("Downloading"), row(app))
        shoot("59-packs-downloading")
        pause.tap()
        let resume = app.buttons["packs.resume.fixture"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(row(app).contains("Paused"), row(app))
        let paused = percent(row(app).components(separatedBy: "Paused").last ?? "")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(percent(row(app).components(separatedBy: "Paused").last ?? ""), paused, "Nothing moves while paused")
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5), "It downloads again")
        XCTAssertGreaterThanOrEqual(percent(pause.value as? String ?? ""), paused, "It picks up where it stopped")
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, "It checks, installs and shows as downloaded: \(row(app))")
        XCTAssertTrue(any(app, "packs.ready").waitForExistence(timeout: 5), "The ready notice shows")
        shoot("59-packs-installed")

        app.buttons["packs.row.fixture"].tap()
        XCTAssertTrue(any(app, "packs.detail.fixture").waitForExistence(timeout: 5), "The detail opens")
        XCTAssertTrue(any(app, "packs.instrument.fixture.fixture-keys").exists)
        let remove = app.buttons["packs.remove.fixture"]
        reveal(remove, in: app)
        XCTAssertTrue(remove.exists)
        remove.tap()
        let confirm = dialogButton(app, "packs.remove.confirm", "Remove pack", timeout: 5)
        XCTAssertTrue(confirm.exists, "Remove asks first")
        confirm.tap()
        XCTAssertTrue(app.buttons["packs.download.fixture"].waitForExistence(timeout: 10), "Removed: it can be downloaded again")
    }

    /// Without a real pause (like Apple-hosted packs) the row offers Cancel, which drops the download.
    @MainActor func testCancelWithoutPause() {
        let app = launch(source: "fixture", fixture: "slow")
        startDownload(app)
        let cancel = app.buttons["packs.cancel.fixture"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["packs.pause.fixture"].exists, "No Pause without pause support")
        cancel.tap()
        XCTAssertTrue(app.buttons["packs.download.fixture"].waitForExistence(timeout: 10), "Back to available")
    }

    /// The launch check finds an emptied cache: damaged, light versions play; Repair downloads it again.
    @MainActor func testDamagedRepair() {
        let app = launch(source: "fixture", fixture: "damaged")
        let repair = app.buttons["packs.repair.fixture"]
        XCTAssertTrue(repair.waitForExistence(timeout: 15), "A damaged pack offers Repair")
        XCTAssertTrue(row(app).contains("damaged"), row(app))
        repair.tap()
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, "Repaired: \(row(app))")
        XCTAssertFalse(app.buttons["packs.repair.fixture"].exists)
    }

    // MARK: Failures

    /// A file arrives with a changed byte: the check fails, Retry downloads it again and it installs.
    @MainActor func testIntegrityRetry() {
        let app = launch(source: "fixture", fixture: "fail-integrity")
        startDownload(app)
        let retry = app.buttons["packs.retry.fixture"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30), "The damaged download fails")
        XCTAssertTrue(row(app).contains("arrived damaged"), row(app))
        retry.tap()
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, "The second download installs: \(row(app))")
    }

    /// The connection drops halfway: "retrying in 30 s", and Retry continues now.
    @MainActor func testNetworkFailureRetries() {
        let app = launch(source: "fixture-pause", fixture: "fail-network")
        startDownload(app)
        let retry = app.buttons["packs.retry.fixture"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30))
        XCTAssertTrue(row(app).contains("retrying in 30"), row(app))
        retry.tap()
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, row(app))
    }

    // MARK: Checks before a download

    @MainActor func testNeedsStorage() {
        let app = launch(source: "fixture", fixture: "low-storage")
        startDownload(app)
        let removeOthers = dialogButton(app, "packs.storage.need", "Remove other packs")
        XCTAssertTrue(removeOthers.exists, "The no-room dialog shows")
        shoot("59-packs-storage")
        dialogButton(app, "packs.storage.cancel", "Cancel").tap()
        XCTAssertTrue(eventually { self.row(app).contains("Not enough space") }, row(app))
        XCTAssertTrue(app.buttons["packs.retry.fixture"].exists, "Check again")
    }

    /// A large pack on cellular asks first; "Wait for Wi-Fi" leaves it waiting, "Use cellular" starts it.
    @MainActor func testCellularPrompt() {
        let app = launch(source: "fixture", fixture: "cellular")
        startDownload(app)
        let wait = dialogButton(app, "packs.cellular.wait", "Wait for Wi-Fi")
        XCTAssertTrue(wait.exists, "The cellular dialog shows")
        shoot("59-packs-cellular")
        wait.tap()
        XCTAssertTrue(eventually { self.row(app).contains("Waiting for Wi-Fi") }, row(app))
        app.buttons["packs.cellular.allow"].firstMatch.tap()
        XCTAssertTrue(dialogButton(app, "packs.cellular.wait", "Wait for Wi-Fi").exists, "The row's button opens the dialog again")
        dialogButton(app, "packs.cellular.allow.dialog", "Use cellular").tap()
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, row(app))
    }

    @MainActor func testOffline() {
        let app = launch(source: "fixture", fixture: "offline")
        XCTAssertTrue(any(app, "packs.offline").waitForExistence(timeout: 10), "The offline notice shows")
        startDownload(app)
        XCTAssertTrue(eventually { self.row(app).contains("back online") }, row(app))
        XCTAssertTrue(app.buttons["packs.cancel.fixture"].exists)
    }

    /// Version 1 is installed and the server lists version 2: Update installs it.
    @MainActor func testUpdate() {
        let app = launch(source: "fixture", fixture: "update")
        let update = app.buttons["packs.update.fixture"]
        XCTAssertTrue(update.waitForExistence(timeout: 15), "A newer version is offered")
        XCTAssertTrue(row(app).contains("New version"), row(app))
        update.tap()
        XCTAssertTrue(eventually(60) { self.row(app).contains("Downloaded") }, row(app))
        XCTAssertFalse(app.buttons["packs.update.fixture"].exists)
    }

    // MARK: The screen

    @MainActor func testIntroStorageAndCellularPicker() {
        let app = launch(source: "fixture", intro: true)
        XCTAssertTrue(any(app, "packs.intro").waitForExistence(timeout: 10), "The first-run card shows")
        XCTAssertTrue(app.buttons["packs.intro.dismiss"].exists)
        XCTAssertTrue(any(app, "packs.storage").exists, "The storage bar shows")
        XCTAssertTrue(any(app, "packs.cellular").exists, "The cellular picker shows")
        shoot("59-packs-intro")
    }

    /// UI tests see nothing new by default (`--pack-source=none`): no packs, an honest empty state.
    @MainActor func testNoSourceByDefault() {
        let app = launch(source: nil)
        XCTAssertTrue(any(app, "packs.empty").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["packs.download.fixture"].exists)
    }

    /// Every designed state at once, for the review screenshots (BUILD59_DESIGN §13, item 8).
    @MainActor func testAllStatesScreenshot() {
        let app = launch(source: "fixture", fixture: "all-states")
        XCTAssertTrue(app.buttons["packs.cancel.fixture-1"].waitForExistence(timeout: 15), "Waiting offline offers Cancel")
        shoot("59-packs-all-states-1")
        let repair = app.buttons["packs.repair.fixture-12"]
        reveal(repair, in: app)
        XCTAssertTrue(repair.exists, "Damaged offers Repair")
        shoot("59-packs-all-states-2")
    }
}
