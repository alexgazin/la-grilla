import XCTest

/// 60 · "Whole song in one tap" (design §5, §16): from Projects to a new project in one Undo, the
/// free version offline, the words failing quietly, a step finished on this iPhone, Stop, "Sing over
/// it", the entry points and Claude not connected. Answers are canned (`--claude-stub`, the same as
/// `--claude-fixture`), never the network; without it Claude is not connected.
final class Build60SongUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = [], stub: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--project-store-id", UUID().uuidString, "--screen", screen,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (stub ? ["--claude-stub"] : []) + extra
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

    /// Scrolls the sheet until the element is fully on screen, above the floating bar.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<12 {
            let viewport = scroll.frame.intersection(app.frame), frame = element.frame
            if element.exists, element.isHittable, frame.minY >= viewport.minY + 8, frame.maxY <= viewport.maxY - 96 { return }
            if element.exists, frame.height > 0, frame.minY < viewport.minY + 8 { scroll.swipeDown() } else { scroll.swipeUp() }
        }
    }

    @MainActor private func openFromProjects(_ app: XCUIApplication) {
        app.buttons["Projects"].tap()
        let card = app.buttons["project.whole-song"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Projects offers a whole song")
        card.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
    }

    @MainActor private func build(_ app: XCUIApplication) {
        let build = app.buttons["song.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5) && build.isEnabled)
        build.tap()
        XCTAssertTrue(any(app, "song.steps").waitForExistence(timeout: 10), "The steps replace the request")
    }

    /// The steps give way to the result the moment the song is built, so a row can leave between
    /// two reads. A query count is 0 for a row that is gone; reading `.value` would fail the test.
    /// 85: the Intel machines run the song's code unoptimised; the last step (the guide's choir) was still being computed after 110 seconds.
    @MainActor private func done(_ app: XCUIApplication, _ rows: [Int], timeout: TimeInterval = 30) -> Bool {
        eventually(Host.pace > 1 ? max(timeout, 150) : timeout) {
            app.buttons["song.sing"].exists || rows.allSatisfy { row in
                app.descendants(matching: .any)
                    .matching(NSPredicate(format: "identifier == %@ AND value == %@", "song.step.\(row)", "done")).count > 0
            }
        }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testWholeSongFromProjects() {
        let app = launch()
        openFromProjects(app)
        let text = app.textFields["song.text"].exists ? app.textFields["song.text"] : app.textViews["song.text"]
        reveal(text, in: app)
        text.tap()
        text.typeText("warm indie pop about summer by the sea")
        let english = app.buttons["song.language.1"]
        reveal(english, in: app)
        english.tap()
        let claude = app.buttons["song.engine.claude"]
        reveal(claude, in: app)
        XCTAssertTrue(claude.isEnabled && claude.label.contains("$"), "Claude's price is shown before: \(claude.label)")
        shoot("60-whole-song-request")
        build(app)
        XCTAssertTrue(any(app, "song.spent").exists, "What Claude spent so far is shown while it works")
        XCTAssertTrue(done(app, [0, 1, 2, 3, 4, 5]), "Every step is done")
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 10), "The preview offers Sing over it")
        shoot("60-whole-song-preview")
        let lyrics = any(app, "song.preview.lyrics")
        reveal(lyrics, in: app)
        XCTAssertTrue(lyrics.exists, "Claude's lyrics draft is in the preview")
        let cost = any(app, "song.cost")
        reveal(cost, in: app)
        XCTAssertTrue(cost.label.contains("$") && cost.label.contains("requests: 3"), "The cost after: \(cost.label)")
        app.buttons["song.take"].tap()
        XCTAssertTrue(app.staticTexts["Summer by the sea"].waitForExistence(timeout: 15), "A new project with the song's name is open")
        XCTAssertTrue(eventually { app.buttons["Undo"].firstMatch.isEnabled })
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["grid.empty-state"].waitForExistence(timeout: 10), "One Undo brings the empty new song back")
    }

    @MainActor func testOffline() {
        let app = launch("grid", ["--network-fixture=offline"])
        openFromProjects(app)
        XCTAssertTrue(any(app, "song.offline").waitForExistence(timeout: 5))
        let claude = app.buttons["song.engine.claude"]
        reveal(claude, in: app)
        XCTAssertFalse(claude.isEnabled, "Claude's tile is off without a network")
        XCTAssertTrue(app.buttons["song.engine.iphone"].isSelected)
        build(app)
        XCTAssertTrue(done(app, [0, 1, 2, 3, 5]))
        XCTAssertFalse(any(app, "song.step.4").exists, "No lyrics step on this iPhone")
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "song.preview.lyrics").exists)
        let cost = any(app, "song.cost")
        reveal(cost, in: app)
        XCTAssertTrue(cost.label.contains("free"), cost.label)
    }

    @MainActor func testLyricsFail() {
        let app = launch("grid", ["--claude-stub-fail=lyrics"])
        openFromProjects(app)
        build(app)
        let error = any(app, "song.error")
        XCTAssertTrue(error.waitForExistence(timeout: 30), "The song is built without words, and says so")
        XCTAssertFalse(any(app, "song.preview.lyrics").exists)
        let again = app.buttons["song.lyrics.again"]
        reveal(again, in: app)
        XCTAssertTrue(again.exists && again.label.contains("$"), "Retry lyrics with its price")
        XCTAssertTrue(app.buttons["song.sing"].exists)
    }

    @MainActor func testStepFail() {
        let app = launch("grid", ["--claude-stub-fail=step-2"])
        openFromProjects(app)
        build(app)
        let offline = app.buttons["song.step.2.offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 20), "Finish on this iPhone is offered under the failed step")
        XCTAssertTrue(app.buttons["song.step.2.retry"].label.contains("$"))
        offline.tap()
        XCTAssertTrue(done(app, [2], timeout: 20))
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 20))
        let cost = any(app, "song.cost")
        reveal(cost, in: app)
        XCTAssertFalse(any(app, "song.preview.lyrics").exists, "Finished on this iPhone: no words")
    }

    @MainActor func testStepFailRowSaysIPhone() {
        let app = launch("grid", ["--claude-stub-fail=step-2"])
        openFromProjects(app)
        build(app)
        let offline = app.buttons["song.step.2.offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 20))
        offline.tap()
        let row = any(app, "song.step.2")
        XCTAssertTrue(eventually(20) { row.exists && row.label.contains("iPhone") }, "The step done on this iPhone says so in words")
    }

    @MainActor func testStop() {
        let app = launch()
        openFromProjects(app)
        build(app)
        app.buttons["song.stop"].tap()
        XCTAssertTrue(any(app, "song.stopped").waitForExistence(timeout: 5), "Stopped, with what it cost")
        XCTAssertTrue(any(app, "song.stopped").label.contains("Stopped"))
        XCTAssertTrue(app.buttons["song.build"].exists, "Back to the request; nothing was applied")
        app.buttons["song.close"].tap()
        XCTAssertFalse(app.staticTexts["Summer by the sea"].exists, "The song did not change")
    }

    @MainActor func testSingOverIt() {
        let app = launch()
        openFromProjects(app)
        build(app)
        let sing = app.buttons["song.sing"]
        XCTAssertTrue(sing.waitForExistence(timeout: 30))
        sing.tap()
        XCTAssertTrue(app.navigationBars["Audio tracks"].waitForExistence(timeout: 20), "Sing over it opens the vocal studio")
        let voice = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Voice'")).firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 10), "A Voice track waits for the lead vocal")
        shoot("60-whole-song-sing")
    }

    @MainActor func testEntryPoints() {
        let app = launch("empty-jam")
        app.buttons["Grid"].firstMatch.tap()
        let empty = app.buttons["grid.empty-whole-song"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "The empty song offers a whole song first")
        XCTAssertTrue(app.buttons["grid.empty-claude"].exists, "Compose with Claude stays")
        empty.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        app.buttons["song.close"].tap()
        app.buttons["tools.more"].tap()
        let tools = app.buttons["tools.whole-song"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        tools.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        app.buttons["song.close"].tap()
        // The first screen's card.
        let welcome = XCUIApplication()
        welcome.launchArguments = ["--uitesting", "--respect-welcome", "--show-welcome", "--claude-stub", "--project-store-id", UUID().uuidString,
                                   "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        welcome.keepLogQuiet(); welcome.launch()
        let card = welcome.buttons["welcome.whole-song"]
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        XCTAssertTrue(welcome.navigationBars["Whole song"].waitForExistence(timeout: 15))
    }

    @MainActor func testAssistantExample() {
        let app = launch()
        app.buttons["assistant.open"].tap()
        let examples = app.buttons["assistant.examples"]
        XCTAssertTrue(examples.waitForExistence(timeout: 10))
        examples.tap()
        let example = app.buttons["assistant.example.whole-song"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        example.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        let text = app.textFields["song.text"].exists ? app.textFields["song.text"] : app.textViews["song.text"]
        XCTAssertTrue((text.value as? String ?? "").contains("sad indie pop"), "The example's words are in the description")
    }

    @MainActor func testNotConnected() {
        let app = launch("grid", [], stub: false)
        openFromProjects(app)
        let connect = app.buttons["song.connect"]
        reveal(connect, in: app)
        XCTAssertTrue(connect.exists, "Connect Claude is offered")
        XCTAssertTrue(app.buttons["song.engine.iphone"].isSelected, "This iPhone is chosen")
        XCTAssertFalse(app.buttons["song.engine.claude"].isEnabled)
    }
}
