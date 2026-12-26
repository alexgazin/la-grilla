import XCTest

/// 66 · AI surfaces and AI compliance (December 2026 guidelines report, P0 and #47). Canned answers
/// (`--ai-fixture`) with `--ai-fixture-consent`, which starts each launch with nothing allowed and
/// makes canned answers ask for consent like real requests:
/// - App Store 5.1.2(i): before the first send, the sheet says what is sent and never sent, where it
///   goes, retention and training, links both privacy policies and offers "Send to Claude" or "Not
///   now — on this iPhone"; declining makes the version on this iPhone, nothing goes to Claude.
/// - Anthropic Usage Policy: Claude's results say "Claude · Anthropic", the iPhone's "On this iPhone".
/// - #47: A/B before Apply, the changed bars, Apply as one Undo.
/// - Settings › Claude: each kind of data on or off, withdrawable.
final class Build66AIUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String = "assistant", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", screen,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--ai-fixture", "--ai-fixture-consent"] + extra
        app.keepLogQuiet(); app.launch()
        if screen == "assistant" { XCTAssertTrue(app.navigationBars["Claude"].waitForExistence(timeout: 30)) }
        if screen == "grid" { XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30)) }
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

    /// Turns a SwiftUI toggle on: the row is one element, the switch inside it is what flips.
    @MainActor private func switchOn(_ toggle: XCUIElement) {
        guard (toggle.value as? String) != "1" else { return }
        // The knob sits at the trailing edge; a tap on the row's label does not flip it.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if !eventually(3, { (toggle.value as? String) == "1" }) {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        }
        XCTAssertTrue(eventually { (toggle.value as? String) == "1" }, "\(toggle.identifier) is on")
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Scrolls the Assistant towards a control until all of it is on screen.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["assistant.review-scroll"]
        for _ in 0..<10 {
            let viewport = scroll.frame.intersection(app.frame), frame = element.frame
            if element.exists, element.isHittable, frame.minY >= viewport.minY + 8, frame.maxY <= viewport.maxY - 8 { return }
            if element.exists, frame.height > 0, frame.minY < viewport.minY + 8 { scroll.swipeDown() } else { scroll.swipeUp() }
        }
    }

    @MainActor private func ask(_ words: String, in app: XCUIApplication) {
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        reveal(input, in: app)
        input.tap()
        input.typeText(words)
        let generate = app.buttons["assistant.generate"]
        reveal(generate, in: app)
        XCTAssertTrue(generate.isEnabled)
        generate.tap()
    }

    /// The sheet before the first send: who, what, never what, where, how long, both policies, two choices.
    @MainActor private func assertConsentSheet(_ app: XCUIApplication, onDevice: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let allow = app.buttons["ai.scope.allow"], later = app.buttons["ai.scope.later"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "Asked before anything is sent", file: file, line: line)
        XCTAssertEqual(allow.label, "Send to Claude", file: file, line: line)
        XCTAssertEqual(later.label, onDevice ? "Not now — on this iPhone" : "Not now", file: file, line: line)
        XCTAssertEqual(any(app, "ai.consent.title").label, "Send to Claude?", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.sent.0").exists, "What is sent", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.never").label.contains("audio"), "What is never sent", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.where").label.contains("Anthropic"), "Where it goes", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.retention").label.contains("30 days"), "How long it is kept", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.retention").label.contains("does not train"), "Not used for training", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.withdraw-note").label.contains("Settings"), "How to take it back", file: file, line: line)
        XCTAssertTrue(any(app, "ai.consent.policy").exists && any(app, "ai.consent.anthropic-policy").exists, "Both privacy policies", file: file, line: line)
        XCTAssertTrue(any(app, "ai.mark.claude").exists, "Claude · Anthropic", file: file, line: line)
    }

    // MARK: 5.1.2(i) · Not now — on this iPhone

    @MainActor func testNotNowMakesTheEditOnThisIPhoneAndSendsNothing() {
        let app = launch()
        XCTAssertEqual(app.staticTexts["assistant.ai-status"].value as? String, "claude", "The fixture counts as connected")
        // 65: this iPhone makes these instruments for the part itself.
        ask("Quiet ambient, no drums: handpan and bansuri flute, 4 bars", in: app)
        assertConsentSheet(app, onDevice: true)
        shoot("66-ai-consent-sheet")
        app.buttons["ai.scope.later"].tap()
        XCTAssertTrue(eventually { !app.buttons["ai.scope.allow"].exists }, "The sheet closes")
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 15), "The version on this iPhone is ready to apply")
        XCTAssertTrue(any(app, "ai.mark.local").exists, "Marked as made on this iPhone")
        XCTAssertEqual(any(app, "ai.cost").label, "On this iPhone · free")
        XCTAssertEqual(app.staticTexts["assistant.engine"].label, "On this iPhone")
        let explanation = any(app, "ai.explanation")
        XCTAssertFalse(explanation.exists && explanation.label.contains("Fixture"), "Nothing came from Claude")
        shoot("66-ai-on-this-iphone")
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.navigationBars["Claude"].exists }, "Apply closes the Assistant")
        XCTAssertTrue(eventually { app.buttons["Undo"].firstMatch.isEnabled }, "One Undo brings the song back")
    }

    // MARK: Send to Claude · the mark, A/B, the changed bars, one Undo

    @MainActor func testSendToClaudeMarksTheAnswerComparesAAndBAndAppliesAsOneUndo() {
        let app = launch("grid")
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled)
        app.buttons["assistant.open"].tap()
        XCTAssertTrue(app.navigationBars["Claude"].waitForExistence(timeout: 10))
        ask("make it sadder and warmer", in: app)
        assertConsentSheet(app, onDevice: true)
        app.buttons["ai.scope.allow"].tap()
        let explanation = any(app, "ai.explanation")
        XCTAssertTrue(explanation.waitForExistence(timeout: 15), "Claude's answer is previewed first")
        XCTAssertTrue(explanation.label.contains("Fixture"), explanation.label)
        XCTAssertEqual(app.staticTexts["assistant.engine"].label, "Claude", "The answer is marked as Claude's")
        XCTAssertTrue(any(app, "ai.mark.claude").exists, "Claude · Anthropic")
        // A/B: the song as it is and the proposal, over the same bars.
        let before = app.buttons["ai.listen.a"], after = app.buttons["ai.listen"]
        reveal(after, in: app)
        XCTAssertTrue(before.waitForExistence(timeout: 5) && after.exists, "A · Before and B · After")
        XCTAssertEqual(before.label, "A · Before")
        XCTAssertEqual(after.label, "B · After")
        // What changes, worked out from the two songs before Apply.
        XCTAssertTrue(eventually { self.any(app, "ai.diff").exists || self.any(app, "ai.diff.line.0").exists }, "What changes is shown before Apply")
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled, "Nothing changed before Apply")
        shoot("66-ai-claude-preview")
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.navigationBars["Claude"].exists }, "Apply closes the Assistant")
        XCTAssertTrue(eventually { app.buttons["Undo"].firstMatch.isEnabled }, "One Undo brings the song back")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(eventually { !app.buttons["Undo"].firstMatch.isEnabled }, "A single Undo step")
    }

    /// Allowed once, asked never again for the same kind (until it is withdrawn).
    @MainActor func testConsentIsAskedOncePerKind() {
        let app = launch()
        ask("make it sadder and warmer", in: app)
        assertConsentSheet(app, onDevice: true)
        app.buttons["ai.scope.allow"].tap()
        XCTAssertTrue(any(app, "ai.explanation").waitForExistence(timeout: 15))
        let discard = app.buttons["ai.discard"]
        reveal(discard, in: app)
        discard.tap()
        let generate = app.buttons["assistant.generate"]
        reveal(generate, in: app)
        generate.tap()
        XCTAssertTrue(any(app, "ai.explanation").waitForExistence(timeout: 15), "The second request goes straight on")
        XCTAssertFalse(app.buttons["ai.scope.allow"].exists, "No second sheet for the same kind of data")
    }

    // MARK: Settings › Claude · each kind on or off

    @MainActor func testSettingsListEachKindOfDataAndTakeItBack() {
        let app = launch("settings")
        let music = app.switches["ai.consent.scope.1"]
        for _ in 0..<16 { if music.exists && music.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(music.waitForExistence(timeout: 5), "Each kind of data has its own switch")
        XCTAssertEqual(music.value as? String, "0", "Nothing is allowed before it is asked")
        for raw in [2, 4, 8, 16, 32] {
            let kind = app.switches["ai.consent.scope.\(raw)"]
            for _ in 0..<4 { if kind.exists { break }; app.swipeUp() }
            XCTAssertTrue(kind.exists, "Kind \(raw)")
        }
        // 84: the links stand below the last kind, and the list makes its rows as they come near.
        for link in ["ai.consent.policy", "ai.consent.anthropic-policy"] {
            for _ in 0..<4 { if any(app, link).exists { break }; app.swipeUp(velocity: .slow) }
            XCTAssertTrue(any(app, link).exists, "Both privacy policies: \(link)")
        }
        // The way to the links leaves the first kind above the sheet's bar, where it still counts as hittable: a tap there
        // meets the status bar, and the list goes back to its top.
        for _ in 0..<6 { if music.exists { break }; app.swipeDown(velocity: .slow) }
        XCTAssertTrue(app.reach(music, in: app.sheetBand()), "The first kind is clear of the bar")
        switchOn(music)
        let withdraw = any(app, "ai.consent.withdraw")
        for _ in 0..<8 { if withdraw.exists { break }; app.swipeDown() }
        XCTAssertTrue(withdraw.waitForExistence(timeout: 5), "Withdraw appears once something is allowed")
        app.reach(withdraw, in: app.sheetBand())
        shoot("66-ai-settings-consent")
        withdraw.tap()
        for _ in 0..<16 { if music.exists && music.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(eventually { music.value as? String == "0" }, "Withdrawn: the switch is off again")
    }
}
