import XCTest

/// Build 66 · G: report and block where La Grilla shows what other people made (App Review Guideline 1.2): the remix
/// credit in Export › Remix link, the room nearby and Settings › Shared songs and rooms. Each launch has its own
/// project store and its own block list, so the tests never see each other's names. Send stays in the app in UI tests.
final class Build66SafetyUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 400 }

    /// The remix link fixture of Build54UITests: a four-bar starter, "Shared groove", shared by "Ana".
    static let remixLink = Build54UITests.remixLink

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--screen", "grid"] + extra
        app.keepLogQuiet()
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

    @MainActor private func command(_ text: String, in app: XCUIApplication) {
        app.buttons["commands.open"].tap()
        let field = app.textFields["commands.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text + "\n")
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    /// A menu item by its identifier, or by its title where the system menu drops identifiers.
    @MainActor private func menuItem(_ identifier: String, _ title: String, in app: XCUIApplication) -> XCUIElement {
        let byIdentifier = app.buttons[identifier].firstMatch
        if byIdentifier.waitForExistence(timeout: 3) { return byIdentifier }
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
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

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Opens the fixture as a new song and shows its credit in Export › Remix link.
    @MainActor private func openRemixCredit(_ app: XCUIApplication) {
        app.open(URL(string: Self.remixLink)!)
        let title = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'my version'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "The remix opens as a new song")
        command("export", in: app)
        XCTAssertTrue(app.navigationBars["Export"].waitForExistence(timeout: 10))
        let credit = any(app, "remix.credit")
        reveal(credit, in: app)
        XCTAssertTrue(credit.label.contains("Ana"), credit.label)
    }

    // MARK: Remix links

    /// Block from the credit: the row says so, the author's link no longer opens, and Settings can unblock.
    @MainActor func testBlockingARemixAuthorStopsTheirLinksUntilUnblocked() {
        let app = launch()
        openRemixCredit(app)
        let safety = any(app, "remix.safety")
        reveal(safety, in: app)
        XCTAssertTrue(safety.exists, "Report or block sits under the credit")
        safety.tap()
        let block = menuItem("remix.block", "Block Ana", in: app)
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()
        let blocked = any(app, "remix.blocked")
        XCTAssertTrue(blocked.waitForExistence(timeout: 5))
        XCTAssertTrue(blocked.label.contains("You blocked Ana"), blocked.label)
        XCTAssertTrue(app.buttons["remix.unblock"].exists)
        shoot("66-remix-blocked")
        app.navigationBars["Export"].buttons["Cancel"].tap()

        // The same link again: nothing opens, and the message says where to undo it.
        app.open(URL(string: Self.remixLink)!)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "You blocked Ana")).firstMatch.exists)
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Settings › Shared songs and rooms")).firstMatch.exists)
        alert.buttons["OK"].firstMatch.tap()

        // Settings › Shared songs and rooms: Ana is listed; Unblock empties the list.
        command("settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let row = any(app, "safety.blocked.0")
        reveal(row, in: app)
        // 84: Settings are a form that holds only the rows on the screen. With this row at the very bottom the one under it would be
        // missing, and Unblock would be tapped in the strip of the home indicator, where no tap arrives.
        app.reach(row, in: app.sheetBand())
        XCTAssertTrue(row.exists && row.staticTexts["Ana"].exists, "Ana is on the list")
        XCTAssertTrue(any(app, "safety.report").exists, "a report is one tap away")
        shoot("66-settings-blocked")
        app.buttons["safety.unblock.0"].tap()
        XCTAssertTrue(any(app, "safety.blocked.none").waitForExistence(timeout: 5))
    }

    /// Report from the credit: what is reported, the reasons, the public contact; Send with "Also block" blocks too.
    @MainActor func testReportingASharedSongShowsTheContactAndCanBlock() {
        let app = launch()
        openRemixCredit(app)
        let safety = any(app, "remix.safety")
        reveal(safety, in: app)
        safety.tap()
        let report = menuItem("remix.report", "Report", in: app)
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        let subject = any(app, "report.subject")
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        XCTAssertTrue(subject.label.contains("Shared groove") && subject.label.contains("Ana"), subject.label)
        for reason in ["Offensive or hateful", "Harassment or threats", "Sexual content", "Someone else's work without permission", "Something else"] {
            XCTAssertTrue(app.buttons[reason].exists || app.staticTexts[reason].exists, "\(reason) is a reason")
        }
        let harassment = app.buttons["Harassment or threats"].firstMatch
        (harassment.exists ? harassment : app.staticTexts["Harassment or threats"].firstMatch).tap()
        let contact = any(app, "report.contact")
        reveal(contact, in: app)
        XCTAssertTrue(contact.exists, "the published contact")
        let alsoBlock = app.switches["report.block"]
        reveal(alsoBlock, in: app)
        XCTAssertTrue(alsoBlock.exists)
        flip(alsoBlock, to: true)
        shoot("66-report")
        app.buttons["report.send"].tap()
        XCTAssertTrue(eventually { !subject.exists }, "Send closes the report")
        let blocked = any(app, "remix.blocked")
        reveal(blocked, in: app)
        XCTAssertTrue(blocked.waitForExistence(timeout: 5), "Also block blocked Ana")
    }

    // MARK: The room nearby

    /// The host blocks a guest: the guest leaves the room, and the name is on the list in Settings.
    @MainActor func testTheHostBlocksAGuest() {
        let app = launch(["--room-transport=loopback", "--room-fixture=peer-bot-join"])
        app.buttons["Projects"].firstMatch.tap()
        let open = any(app, "room.open")
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        app.reach(open, in: app.sheetBand()); open.tap()
        let intro = any(app, "room.intro.continue")
        XCTAssertTrue(intro.waitForExistence(timeout: 10))
        intro.tap()
        let name = app.alerts.firstMatch
        if name.waitForExistence(timeout: 5) {
            name.textFields.firstMatch.typeText("Tester")
            name.buttons["Continue"].firstMatch.tap()
        }
        let host = any(app, "room.host")
        XCTAssertTrue(host.waitForExistence(timeout: 15))
        app.reach(host, in: app.sheetBand()); host.tap()
        let admit = app.alerts.firstMatch
        XCTAssertTrue(admit.waitForExistence(timeout: 10), "Bot wants to join · code")
        admit.buttons["Let in"].firstMatch.tap()
        let guest = any(app, "room.participant.1")
        XCTAssertTrue(guest.waitForExistence(timeout: 10))
        let menu = any(app, "room.participant.1.menu")
        XCTAssertTrue(menu.exists)
        XCTAssertEqual(menu.label, "Options for Bot")
        menu.tap()
        XCTAssertTrue(menuItem("room.participant.1.report", "Report", in: app).exists, "Report is in the menu")
        let block = menuItem("room.participant.1.block", "Block Bot", in: app)
        XCTAssertTrue(block.exists)
        block.tap()
        XCTAssertTrue(eventually(15) { !guest.exists }, "Bot is out of the room")
        let close = any(app, "room-panel.close")   // 84: it asked for "room-panel.done", which no screen has, and typed under the sheet
        XCTAssertTrue(close.waitForExistence(timeout: 5)); close.tap()
        command("settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let row = any(app, "safety.blocked.0")
        reveal(row, in: app)
        XCTAssertTrue(row.exists && row.staticTexts["Bot"].exists, "Bot is on the list")
    }
}
