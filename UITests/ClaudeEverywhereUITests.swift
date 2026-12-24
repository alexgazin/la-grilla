import XCTest

/// 59 · Claude everywhere: the Grid's Claude button, a Claude edit in the Assistant (preview →
/// Apply → one Undo), a new-song request opening the composer with the words, the card shown
/// when Claude isn't connected, the new-project Claude card, the Create menu and What's New.
/// Answers are canned (`--ai-fixture`), never the network; without it Claude is not connected.
final class ClaudeEverywhereUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = [], fixture: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", screen,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (fixture ? ["--ai-fixture"] : []) + extra
        app.keepLogQuiet(); app.launch()
        let ready = screen == "assistant" ? app.navigationBars["Claude"] : app.buttons["perform.transport"]
        XCTAssertTrue(ready.waitForExistence(timeout: 30))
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

    @MainActor private func firstChord(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
    }

    @MainActor private func openComposerConsenting(_ app: XCUIApplication) -> XCUIElement {
        let title = app.navigationBars["Compose with Claude"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "The Claude composer opens")
        let allow = app.buttons["ai.consent.allow"]
        // Consent is remembered on the device: a simulator that already allowed goes straight on.
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        return title
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    // MARK: The Grid

    @MainActor func testTheGridsClaudeButtonOpensTheAssistant() {
        let app = launch()
        let claude = app.buttons["assistant.open"]
        XCTAssertTrue(claude.waitForExistence(timeout: 10), "The tools row has the Claude button")
        XCTAssertEqual(claude.label, "Claude: compose in words")
        claude.tap()
        XCTAssertTrue(app.navigationBars["Claude"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Claude, your co-author"].exists, "The Assistant names Claude first")
        XCTAssertEqual(app.staticTexts["assistant.ai-status"].value as? String, "claude", "The fixture counts as connected")
        shoot("59-assistant-claude")
    }

    @MainActor func testTheCreateMenuStartsWithClaude() {
        let app = launch()
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let create = app.buttons["tools.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 5) || app.buttons["Create"].firstMatch.waitForExistence(timeout: 3))
        (create.exists ? create : app.buttons["Create"].firstMatch).tap()
        let compose = app.buttons["tools.claude-compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 5), "Compose a track with Claude is in Create")
        compose.tap()
        _ = openComposerConsenting(app)
        XCTAssertTrue(app.buttons["ai.compose"].waitForExistence(timeout: 8))
    }

    // MARK: The Assistant

    @MainActor func testAClaudeEditPreviewsAppliesAndUndoesOnce() {
        let app = launch()
        let chord = firstChord(app)
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        let original = chord.label
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled)
        app.buttons["assistant.open"].tap()
        XCTAssertTrue(app.navigationBars["Claude"].waitForExistence(timeout: 10))
        ask("make it sadder and warmer", in: app)
        let explanation = any(app, "ai.explanation")
        XCTAssertTrue(explanation.waitForExistence(timeout: 15), "Claude's answer is previewed first")
        XCTAssertTrue(explanation.label.contains("Fixture"), explanation.label)
        XCTAssertTrue(any(app, "ai.row.0").exists, "Every change is listed")
        XCTAssertTrue(app.buttons["ai.listen"].exists && app.buttons["ai.again"].exists, "Listen and Try again")
        XCTAssertEqual(app.staticTexts["assistant.engine"].label, "Claude", "The answer is marked as Claude's")
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled, "Nothing changed before Apply")
        shoot("59-assistant-claude-edit")
        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.navigationBars["Claude"].exists }, "Apply closes the Assistant")
        XCTAssertTrue(eventually { self.firstChord(app).label.contains("Am") && app.buttons["Undo"].firstMatch.isEnabled },
                      "Claude's chords are in the song: \(firstChord(app).label)")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(eventually { self.firstChord(app).label == original && !app.buttons["Undo"].firstMatch.isEnabled },
                      "One Undo brings the song back")
    }

    @MainActor func testANewSongRequestOpensTheComposerWithTheWords() {
        let app = launch("assistant")
        ask("compose a lo-fi track about rain", in: app)
        _ = openComposerConsenting(app)
        let mood = any(app, "ai.mood")
        XCTAssertTrue(mood.waitForExistence(timeout: 8))
        XCTAssertTrue((mood.value as? String ?? "").contains("lo-fi track about rain"), "The words are in the request: \(mood.value as? String ?? "")")
        shoot("59-composer-from-words")
    }

    @MainActor func testWithoutClaudeTheCardLeadsToSettingsAndKeepsTheWords() {
        let app = launch("assistant", fixture: false)
        XCTAssertEqual(app.staticTexts["assistant.ai-status"].value as? String, "notConnected", "No key and no fixture: not connected")
        ask("make it sadder and warmer", in: app)
        let card = any(app, "assistant.claude-connect")
        XCTAssertTrue(card.waitForExistence(timeout: 8), "The card says how to connect Claude")
        XCTAssertFalse(app.buttons["ai.apply"].exists, "Nothing to apply without Claude")
        shoot("59-claude-not-connected")
        let settings = app.buttons["assistant.claude-settings"]
        reveal(settings, in: app)
        settings.tap()
        // The Assistant is titled "Claude" too (58), so its own bar stays: the settings sheet is
        // known by its Done button.
        let setupClose = app.sheetClose("claude.setup")
        XCTAssertTrue(setupClose.waitForExistence(timeout: 8), "Claude's settings open over the Assistant")
        XCTAssertTrue(any(app, "ai.route").exists && any(app, "ai.claude-intro").exists)
        setupClose.tap()
        XCTAssertTrue(eventually { !setupClose.exists }, "Close closes Claude's settings")
        XCTAssertTrue(app.navigationBars["Claude"].exists, "The Assistant stays open")
        XCTAssertEqual(app.textViews["assistant.input"].value as? String, "make it sadder and warmer", "The words wait")
        // Exact commands still work here.
        let input = app.textViews["assistant.input"]
        reveal(input, in: app)
        // 65: a plain tap on a text view lands at its first character (run 48526743629 tapped at 5,8 pt
        // into the field), so the deletes removed nothing and the field read "tempo 96make it sadder and
        // warmer". A tap below the text puts the caret at its end, as SongEditUITests.replaceText does.
        for _ in 0..<3 {
            input.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.95)).tap()
            let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: input)
            guard XCTWaiter.wait(for: [focus], timeout: 3) == .completed else { continue }
            let current = input.value as? String ?? ""
            if !current.isEmpty { input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)) }
            if (input.value as? String ?? "").isEmpty { break }
        }
        input.typeText("tempo 96")
        XCTAssertEqual(input.value as? String, "tempo 96", "The command replaces the words")
        let generate = app.buttons["assistant.generate"]
        reveal(generate, in: app)
        generate.tap()
        XCTAssertTrue(app.buttons["assistant.apply"].waitForExistence(timeout: 8), "A command needs no Claude")
        XCTAssertFalse(card.exists)
    }

    /// 84 · Without Claude a new song in words the builder can't read is composed on this iPhone: the card offers it, and in Commands mode
    /// it opens at once. The composer has the words, and asks neither for consent nor for a key.
    @MainActor func testWithoutClaudeANewSongInAnyWordsIsComposedOnThisIPhone() {
        let words = "handpan backing in D minor"
        for commandsOnly in [false, true] {
            let app = launch("assistant", fixture: false)
            if commandsOnly {
                let commands = app.buttons["Commands"]
                XCTAssertTrue(commands.waitForExistence(timeout: 8))
                reveal(commands, in: app)
                commands.tap()
                XCTAssertTrue(eventually { app.staticTexts["assistant.ai-status"].value as? String == "commands" }, "Commands only")
            }
            ask(words, in: app)
            if !commandsOnly {
                XCTAssertTrue(any(app, "assistant.claude-connect").waitForExistence(timeout: 8), "The card says how to connect Claude")
                let here = app.buttons["assistant.claude-offline"]
                XCTAssertTrue(here.waitForExistence(timeout: 8), "and offers this iPhone")
                XCTAssertEqual(here.label, "Compose on this iPhone")
                reveal(here, in: app)
                here.tap()
            }
            XCTAssertTrue(app.navigationBars["Compose with Claude"].waitForExistence(timeout: 15), "The composer opens")
            let mood = any(app, "ai.mood")
            XCTAssertTrue(mood.waitForExistence(timeout: 8), "without the consent page")
            XCTAssertTrue((mood.value as? String ?? "").contains(words), "The words are in the request: \(mood.value as? String ?? "")")
            XCTAssertFalse(app.buttons["ai.consent.allow"].exists || app.buttons["ai.setup"].exists, "Nothing is sent, and no key is asked for")
            shoot(commandsOnly ? "84-commands-compose-on-this-iphone" : "84-card-compose-on-this-iphone")
            app.terminate()
        }
    }

    /// 84: parts the track builder can't play (80 bars) keep their reason and the table in Commands mode; the composer on this iPhone is offered beside them.
    @MainActor func testInCommandsModeAFormTheBuilderCannotReadOffersTheTableAndTheComposer() {
        let app = launch("assistant", fixture: false)
        let commands = app.buttons["Commands"]
        XCTAssertTrue(commands.waitForExistence(timeout: 8))
        reveal(commands, in: app)
        commands.tap()
        XCTAssertTrue(eventually { app.staticTexts["assistant.ai-status"].value as? String == "commands" }, "Commands only")
        ask("Part A 8 bars: Am F C G. Part B 80 bars: F G Am Am.", in: app)
        XCTAssertTrue(app.staticTexts["assistant.error"].waitForExistence(timeout: 8), "The reason is shown")
        XCTAssertTrue(app.buttons["assistant.table"].waitForExistence(timeout: 5), "The table is one tap away")
        let here = app.buttons["assistant.compose-here"]
        XCTAssertTrue(here.waitForExistence(timeout: 5), "and so is the composer")
        XCTAssertEqual(here.label, "Compose on this iPhone")
        reveal(here, in: app)
        here.tap()
        XCTAssertTrue(app.navigationBars["Compose with Claude"].waitForExistence(timeout: 15), "The composer opens")
        app.terminate()
    }

    /// 65 · Andrey: instruments for the selected part without Claude are made on this iPhone (the
    /// card offers it, no refusal), and the row of exact commands stays under a long request.
    @MainActor func testWithoutClaudeInstrumentsForThePartAreMadeOnThisIPhone() {
        let app = launch("assistant", fixture: false)
        XCTAssertEqual(app.staticTexts["assistant.ai-status"].value as? String, "notConnected")
        let words = "Quiet ambient, no drums: handpan and bansuri flute, 4 bars"
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        reveal(input, in: app)
        input.tap()
        input.typeText(words)
        XCTAssertTrue(any(app, "assistant.hints").exists, "The commands row stays while a long request is typed")
        let generate = app.buttons["assistant.generate"]
        reveal(generate, in: app)
        generate.tap()
        // As in 59, without Claude the card is the answer and nothing is ready to apply yet; the edit
        // this iPhone found is one tap away on it.
        XCTAssertTrue(any(app, "assistant.claude-connect").waitForExistence(timeout: 8), "The card says how to connect Claude")
        XCTAssertFalse(app.buttons["ai.apply"].exists, "Nothing is applied before the musician chooses")
        let onDevice = app.buttons["assistant.claude-offline"]
        XCTAssertTrue(onDevice.waitForExistence(timeout: 8), "The card offers the edit on this iPhone")
        reveal(onDevice, in: app)
        onDevice.tap()
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 15), "Made on this iPhone, ready to apply")
        XCTAssertTrue(any(app, "ai.row.0").exists, "Every change is listed")
        XCTAssertTrue(eventually { !any(app, "assistant.claude-connect").exists }, "The preview takes the card's place")
        XCTAssertFalse(any(app, "ai.error").exists)
        shoot("65-assistant-instruments-on-this-iphone")
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.navigationBars["Claude"].exists }, "Apply closes the Assistant")
        XCTAssertTrue(eventually { app.buttons["Undo"].firstMatch.isEnabled }, "One Undo brings the song back")
    }

    // MARK: New project and What's New

    @MainActor func testTheNewProjectClaudeCardMakesASongAndOpensTheComposer() {
        let app = launch()
        app.buttons["Projects"].tap()
        let new = app.buttons["project.new"]
        XCTAssertTrue(new.waitForExistence(timeout: 10))
        new.tap()
        XCTAssertTrue(app.navigationBars["New project"].waitForExistence(timeout: 10))
        let card = app.buttons["project.claude"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "The Claude card comes first")
        XCTAssertTrue(card.label.contains("Track with Claude"), card.label)
        shoot("59-new-project-claude")
        card.tap()
        _ = openComposerConsenting(app)
        XCTAssertTrue(app.buttons["ai.compose"].waitForExistence(timeout: 8))
        let form = any(app, "ai.form")
        XCTAssertTrue(form.exists)
        app.buttons["ai.close"].tap()
        XCTAssertTrue(app.staticTexts["grid.empty-state"].waitForExistence(timeout: 10), "A new empty song is open")
        XCTAssertTrue(app.buttons["grid.empty-claude"].exists, "The empty song offers Claude too")
    }

    @MainActor func testWhatsNewOpensWithClaude() {
        let app = launch("grid", ["--whats-new"])
        let tryClaude = app.buttons["whatsnew.try.0"]
        XCTAssertTrue(tryClaude.waitForExistence(timeout: 10), "Claude is the first item of What's New")
        XCTAssertTrue(app.staticTexts["Claude, your co-author"].exists)
        tryClaude.tap()
        _ = openComposerConsenting(app)
    }
}
