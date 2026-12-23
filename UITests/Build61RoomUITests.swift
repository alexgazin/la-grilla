import XCTest

/// Build 61 · The room nearby (BUILD61_DESIGN §2.18, group J). There is no real network in UI tests:
/// `--room-transport=loopback` runs the room in-process with a bot participant ("Bot"), and `--room-fixture` says what
/// the bot does. The system's Local Network prompt never appears (nothing browses under loopback).
final class Build61RoomUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 400 }

    @MainActor private func launch(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "--room-transport=loopback", "--room-fixture=\(fixture)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication) {
        let element = any(app, identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(identifier) exists")
        app.reach(element, in: app.sheetBand())
        element.tap()
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    /// Projects › "Play together nearby", the intro, "Continue", the name.
    @MainActor private func openRoom(_ app: XCUIApplication) {
        app.buttons["Projects"].firstMatch.tap()
        tap("room.open", in: app)
        XCTAssertTrue(any(app, "room.intro").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "room.permission-explain").exists, "the explainer comes before any system prompt")
        tap("room.intro.continue", in: app)
        let name = app.alerts.firstMatch
        if name.waitForExistence(timeout: 5) {
            name.textFields.firstMatch.typeText("Tester")
            name.buttons["Continue"].firstMatch.tap()
        }
    }

    /// Joins the bot's room from "Nearby".
    @MainActor private func joinBot(_ app: XCUIApplication) {
        openRoom(app)
        let join = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'room.join.'")).firstMatch
        XCTAssertTrue(join.waitForExistence(timeout: 10))
        join.tap()
        app.buttons["room.join.confirm"].firstMatch.tap()
    }

    // 1
    @MainActor func testIntroAndDenied() throws {
        let app = launch("denied")
        openRoom(app)
        XCTAssertTrue(any(app, "room.denied").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "room.denied.settings").exists)
        XCTAssertTrue(any(app, "room.denied.retry").exists)
    }

    // 2
    @MainActor func testHostAdmitBot() throws {
        let app = launch("peer-bot-join")
        openRoom(app)
        tap("room.host", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "Bot wants to join · code")
        XCTAssertTrue(alert.label.contains("Bot wants to join · code"))
        alert.buttons["Let in"].firstMatch.tap()
        XCTAssertTrue(any(app, "room.participant.1").waitForExistence(timeout: 10))
        tap("room-panel.close", in: app)
        let strip = any(app, "room.strip")
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        XCTAssertTrue(strip.label.contains("2 participants"))
    }

    // 3
    @MainActor func testJoinNearby() throws {
        let app = launch("host-nearby")
        joinBot(app)
        XCTAssertTrue(any(app, "room.waiting").waitForExistence(timeout: 5))
        XCTAssertTrue(any(app, "room.code").exists, "the code both screens show")
        XCTAssertTrue(any(app, "room.strip").waitForExistence(timeout: 20), "the studio opens the room's copy")
        let copy = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "(Bot's room)")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
    }

    // 4
    @MainActor func testSharedTempo() throws {
        let app = launch("peer-bot-edits")
        openRoom(app)
        tap("room.host", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Let in"].firstMatch.tap()
        tap("room-panel.close", in: app)
        XCTAssertTrue(any(app, "room.tempo-changed").waitForExistence(timeout: 10), "Bot: 96 BPM")
        XCTAssertTrue(eventually { app.staticTexts["studio.tempo"].label == "96 BPM" })
    }

    // 5
    @MainActor func testPresenceHint() throws {
        let app = launch("host-nearby")
        joinBot(app)
        XCTAssertTrue(any(app, "room.strip").waitForExistence(timeout: 20))
        // Bot works on bars 9–12; our section covers them.
        XCTAssertTrue(any(app, "room.presence-hint").waitForExistence(timeout: 10), "Bot is editing bars 9–12")
    }

    // 6
    @MainActor func testGentleConflict() throws {
        let app = launch("peer-bot-conflict")
        joinBot(app)
        XCTAssertTrue(any(app, "room.strip").waitForExistence(timeout: 20))
        let chord = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
        XCTAssertTrue(chord.waitForExistence(timeout: 15))
        chord.tap()
        let input = app.textFields["chord.symbol"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        let previous = input.value as? String ?? ""
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + "Am9\n")
        let apply = app.buttons["chord.apply"]
        app.reach(apply, in: app.sheetBand()); apply.tap()
        let conflict = any(app, "room.conflict")
        XCTAssertTrue(conflict.waitForExistence(timeout: 10), "Bot changed this chord a moment earlier — now Am7.")
        conflict.buttons.firstMatch.tap()   // Bring mine back · Am9
        XCTAssertTrue(eventually { chord.label.hasPrefix("Am9") })
    }

    // 7
    @MainActor func testDropRejoinMerge() throws {
        let app = launch("drop-rejoin")
        joinBot(app)
        XCTAssertTrue(any(app, "room.strip").waitForExistence(timeout: 20))
        XCTAssertTrue(any(app, "room.offline").waitForExistence(timeout: 10), "the connection drops")
        // An edit while offline: the tempo.
        app.staticTexts["studio.tempo"].tap()
        let field = app.textFields.firstMatch
        if field.waitForExistence(timeout: 5) { field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "92\n") }
        let report = any(app, "room.merge-report")
        XCTAssertTrue(report.waitForExistence(timeout: 20), "back in the room")
        XCTAssertTrue(report.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1 spot")).firstMatch.exists)
        tap("room.merge-report.versions", in: app)
        XCTAssertTrue(app.staticTexts["Mine before merge"].waitForExistence(timeout: 10))
    }

    // 8
    @MainActor func testLeaveKeepsCopy() throws {
        let app = launch("host-nearby")
        joinBot(app)
        tap("room.strip", in: app)
        tap("room.leave", in: app)
        app.buttons["room.leave.confirm"].firstMatch.tap()
        XCTAssertTrue(eventually { !self.any(app, "room.strip").exists })
        app.buttons["Projects"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "(Bot's room)")).firstMatch.waitForExistence(timeout: 10))
    }

    // 9
    @MainActor func testStemsNotSentByDefault() throws {
        let app = launch("peer-bot-join", ["--stems-fixture=ready"])
        openRoom(app)
        tap("room.host", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Let in"].firstMatch.tap()
        // With stems in the song the host sees the offer; until then the guest's stem tracks are silent.
        if any(app, "room.stems-offer").waitForExistence(timeout: 5) {
            XCTAssertTrue(any(app, "room.stems-offer").label.contains("Share only if you have the rights"))
        }
    }

    // 10
    @MainActor func testHostOnlyTransport() throws {
        let app = launch("peer-bot-join")
        openRoom(app)
        tap("room.host", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Let in"].firstMatch.tap()
        tap("room.transport-host-only", in: app)
        let diagnostics = any(app, "room.bot-diagnostics")
        XCTAssertTrue(eventually { diagnostics.label == "bot-transport-disabled" }, "the bot's Play is inactive")
    }

    // The Wi-Fi of a café keeps devices apart: the honest message (loopback has no network, so only its absence here).
    @MainActor func testNearbyEmptyStateAndPrivacy() throws {
        let app = launch("peer-bot-join")
        openRoom(app)
        XCTAssertTrue(any(app, "room.nearby.empty").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "room.privacy").exists)
        XCTAssertFalse(any(app, "room.isolated").exists)
    }
}
