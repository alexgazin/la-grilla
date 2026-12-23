import XCTest

/// 66 · K: the first run on a playing loop (not a form), song starters, starter progressions in an empty part,
/// TipKit moments, the one-button microphone primer, the keyboard's Capture and the "New song" App Shortcut.
/// Each launch asks for exactly what it tests (`--first-run`, `--starter-progressions`, `--tipkit`, `--mic-primer`);
/// without those flags UI tests start as before, so the tests of 60 (`--show-welcome`) are unchanged.
final class Build66OnboardingUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }

    @MainActor private func launch(_ extra: [String], store: String = UUID().uuidString) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--project-store-id", store,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func report(_ app: XCUIApplication) -> String {
        (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
    }

    private func field(_ key: String, in report: String) -> String? {
        report.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return condition()
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if element.exists, element.isHittable { return }
            app.scrollViews.firstMatch.swipeUp()
        }
    }

    @MainActor private func chordLabels(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).allElementsBoundByIndex.map(\.label)
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The first launch plays "Pop in four chords" at once with the card over it; no welcome form covers the sound.
    @MainActor func testFirstRunOpensOnAPlayingLoopWithStarters() {
        let store = UUID().uuidString
        let app = launch(["--first-run"], store: store)
        defer { app.terminate() }
        let card = any(app, "firstrun.card")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "The first run's card is over the grid")
        XCTAssertFalse(app.staticTexts["welcome.title"].exists, "No welcome form over the first sound")
        XCTAssertTrue(eventually(15) { self.report(app).contains("actualPlaying=1") }, "The loop already plays: " + report(app))
        XCTAssertEqual(app.staticTexts["firstrun.title"].label, "Your first loop is playing")
        let labels = chordLabels(app)
        XCTAssertEqual(labels.count, 4, "Four bars, a chord each")
        XCTAssertTrue(labels.count == 4 && labels[0].hasPrefix("C") && labels[1].hasPrefix("G") && labels[2].hasPrefix("Am") && labels[3].hasPrefix("F"),
                      "I–V–vi–IV in C: \(labels)")
        for starter in ["popFour", "lofi", "blues12", "ballad"] {
            XCTAssertTrue(app.buttons["firstrun.starter.\(starter)"].exists, "The \(starter) starter is one tap away")
        }
        XCTAssertTrue(app.buttons["firstrun.more"].exists, "The paths of 60 stay one tap away")
        shoot("66-first-run-playing")

        let first = field("project", in: report(app))
        app.buttons["firstrun.starter.blues12"].tap()
        XCTAssertTrue(eventually(15) {
            let now = self.report(app)
            return self.field("project", in: now) != first && now.contains("actualPlaying=1")
        }, "A starter is a new song, playing: " + report(app))
        XCTAssertTrue(eventually(5) { self.chordLabels(app).first?.hasPrefix("A7") == true }, "12-bar blues in A: \(self.chordLabels(app))")
        XCTAssertTrue(card.exists, "The card stays over the starter it opened")

        app.buttons["firstrun.play"].tap()
        XCTAssertTrue(eventually(10) { self.report(app).contains("actualPlaying=0") }, "Play on the card stops the loop")
        app.buttons["firstrun.close"].tap()
        XCTAssertTrue(eventually(5) { !card.exists }, "Close ends the first run")
        app.terminate()

        // The next launch (as in production) opens the studio: no card, no welcome sheet.
        let again = launch(["--respect-welcome"], store: store)
        defer { again.terminate() }
        XCTAssertFalse(any(again, "firstrun.card").waitForExistence(timeout: 3))
        XCTAssertFalse(again.staticTexts["welcome.title"].exists)
    }

    /// "More ways to start" opens the welcome paths of 60 (not a second chooser).
    @MainActor func testFirstRunCardOpensTheWelcomePaths() {
        let app = launch(["--first-run"])
        defer { app.terminate() }
        let more = app.buttons["firstrun.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["welcome.path.compose"].exists)
    }

    /// An empty part offers three progressions in its key; one tap writes a chord a bar (one Undo) and plays it.
    @MainActor func testEmptyPartTeachesWithAProgression() {
        let app = launch(["--starter-progressions"])
        defer { app.terminate() }
        app.buttons["Projects"].tap()
        XCTAssertTrue(app.buttons["project.new"].waitForExistence(timeout: 5)); app.buttons["project.new"].tap()
        XCTAssertTrue(app.buttons["project.template.empty"].waitForExistence(timeout: 5)); app.buttons["project.create"].tap()
        let empty = app.staticTexts["grid.empty-state"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        for id in ["pop", "sad-pop", "fifties"] {
            XCTAssertTrue(app.buttons["grid.progression.\(id)"].exists, "The \(id) progression in C major")
        }
        let pop = app.buttons["grid.progression.pop"]
        XCTAssertTrue(pop.label.contains("C · G · Am · F"), pop.label)
        reveal(pop, in: app)
        pop.tap()
        XCTAssertTrue(eventually(10) { !empty.exists }, "The part has chords now")
        let labels = chordLabels(app)
        XCTAssertTrue(labels.count == 4 && labels[1].hasPrefix("G") && labels[3].hasPrefix("F"), "A chord a bar: \(labels)")
        XCTAssertTrue(eventually(10) { self.report(app).contains("actualPlaying=1") }, "Heard at once")
        app.buttons["Undo"].tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 5), "One Undo takes the whole progression back")
    }

    /// TipKit: the first-chord tip shows above the grid; after a chord is changed, the loop tip takes its place.
    @MainActor func testTipKitMomentsFollowTheFirstChord() {
        let app = launch(["--tipkit", "--screen", "grid"])
        defer { app.terminate() }
        let firstChord = any(app, "tipkit.first-chord")
        XCTAssertTrue(firstChord.waitForExistence(timeout: 20), "The first moment: change a chord")
        shoot("66-tip-first-chord")
        let chord = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
        XCTAssertTrue(chord.waitForExistence(timeout: 10))
        reveal(chord, in: app)
        chord.tap()
        let input = app.textFields["chord.symbol"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        let previous = input.value as? String ?? ""
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + "Dm\n")
        let apply = app.buttons["chord.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually(5) { !app.navigationBars["Edit chord"].exists })
        XCTAssertTrue(eventually(10) { !firstChord.exists }, "The first-chord tip is done once a chord changed")
        XCTAssertTrue(any(app, "tipkit.loop").waitForExistence(timeout: 10), "The loop tip is next")
        XCTAssertFalse(any(app, "tipkit.claude").exists, "One tip at a time")
    }

    /// Without the flags of this file, no tip, card or progression row appears in a UI test.
    @MainActor func testOnboardingStaysOutOfOtherUITests() {
        let app = launch(["--screen", "grid"])
        defer { app.terminate() }
        XCTAssertFalse(any(app, "firstrun.card").waitForExistence(timeout: 3))
        for id in ["tipkit.first-chord", "tipkit.loop", "tipkit.claude", "tipkit.export"] {
            XCTAssertFalse(any(app, id).exists, id)
        }
        XCTAssertFalse(report(app).contains("actualPlaying=1"), "Nothing plays by itself")
    }

    /// 5.1.1(iv): before the system alert, one screen with a single Continue button, then the system decides.
    @MainActor func testMicrophonePrimerHasOnlyContinue() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let probe = XCUIApplication()
        probe.resetAuthorizationStatus(for: .microphone)
        let app = launch(["--mic-primer", "--sheet", "tuner"])
        defer { app.terminate(); app.resetAuthorizationStatus(for: .microphone) }
        let primer = any(app, "mic.primer")
        XCTAssertTrue(primer.waitForExistence(timeout: 20), "The primer comes at the first use, before the system alert")
        XCTAssertEqual(primer.buttons.count, 1, "Only Continue: no Allow, no Not now")
        XCTAssertTrue(primer.buttons["mic.primer.continue"].exists)
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "The system alert waits for Continue")
        shoot("66-mic-primer")
        primer.buttons["mic.primer.continue"].tap()
        var answered = false
        XCTAssertTrue(eventually(15) {
            for alert in springboard.alerts.allElementsBoundByIndex {
                for title in ["Don’t Allow", "Don't Allow"] where alert.buttons[title].exists { alert.buttons[title].tap(); answered = true }
            }
            return answered
        }, "Continue leads to the system alert")
        XCTAssertTrue(eventually(5) { !primer.exists })
    }

    /// Capture: keys played without Record are kept after the fact, as one Undo.
    @MainActor func testKeyboardCaptureKeepsWhatWasPlayed() {
        let app = launch(["--screen", "grid"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["notes.open"].waitForExistence(timeout: 15))
        app.buttons["notes.open"].tap()
        XCTAssertTrue(app.navigationBars["Piano roll"].waitForExistence(timeout: 5))
        app.buttons["notes.add"].tap()
        XCTAssertEqual(app.staticTexts["notes.count"].label, "1")
        app.buttons["keyboard.open"].tap()
        let capture = app.buttons["keyboard.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 8))
        XCTAssertFalse(capture.isEnabled, "Nothing played yet")
        let key = app.buttons["keyboard.key.64"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).press(forDuration: 0.35)
        XCTAssertTrue(eventually(5) { capture.isEnabled }, "A played key can be kept")
        capture.tap()
        XCTAssertTrue(eventually(5) { !capture.isEnabled }, "Kept once")
        app.sheetClose("keyboard").tap()   // 66: the sheets close with an X
        XCTAssertTrue(app.staticTexts["notes.count"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["notes.count"].label, "2")
        app.buttons["notes.undo"].tap()
        XCTAssertEqual(app.staticTexts["notes.count"].label, "1", "One Undo takes the capture back")
    }

    /// The "New song" App Shortcut opens a song starter, playing.
    @MainActor func testNewSongShortcutOpensAStarterPlaying() {
        let app = launch(["--launch-intent", "newSong"])
        defer { app.terminate() }
        XCTAssertTrue(eventually(20) { self.report(app).contains("actualPlaying=1") }, "Playing: " + report(app))
        let labels = chordLabels(app)
        XCTAssertTrue(labels.count == 4 && labels[1].hasPrefix("G") && labels[2].hasPrefix("Am"), "Pop in four chords: \(labels)")
    }
}
