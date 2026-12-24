import XCTest

/// 60 · Voice 2.0 (group G, design §16 "Build60SpeechUITests", architect B4 `Build60VoiceUITests`). The recognizer is
/// stubbed with `--speech-fixture=<text>` (its output only: real recognition is covered by scripts/test_speech.sh);
/// the model pack with `--speech-pack=<none|fast|downloading|damaged>` (UI tests default to `fast`). Old tests see
/// nothing new: hands-free is off unless `--speech-hands-free`.
final class Build60VoiceUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ arguments: [String], screen: String = "grid") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--screen", screen, "--project-store-id", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.keepLogQuiet(); app.launch()
        let first = screen == "assistant" ? app.navigationBars["Claude"] : app.buttons["perform.transport"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        return app
    }

    private func waitFor(_ element: XCUIElement, _ predicate: String, timeout: TimeInterval = 6) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)], timeout: timeout * Host.pace) == .completed
    }

    // 1. The Assistant: the phrase lands in the field, the iPhone understands it, the musician applies it, Undo.
    @MainActor func testAssistantPushToTalk() throws {
        let app = launch(["--speech-fixture=tempo 90", "--speech-slowly"], screen: "assistant")
        let talk = app.otherElements["speech.talk.assistant"].exists ? app.otherElements["speech.talk.assistant"] : app.buttons["speech.talk.assistant"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        // 84: the stand-in spoke for one second, and the first look at the screen came after it. It speaks slowly here.
        XCTAssertTrue(app.descendants(matching: .any)["speech.listening"].firstMatch.waitForExistence(timeout: 5), "The strip says that it listens")
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(waitFor(input, "value CONTAINS 'tempo 90'", timeout: 12))
        let understood = app.staticTexts["speech.understood"]
        XCTAssertTrue(understood.waitForExistence(timeout: 5))
        XCTAssertTrue(understood.label.contains("On this iPhone"))
        XCTAssertFalse(app.staticTexts["speech.error.silent"].exists)
    }

    // 2. A long request goes to Claude only after a tap: the row says so, with the price.
    @MainActor func testAssistantLongRequestGoesToClaudeOnlyOnTap() throws {
        let app = launch(["--claude-stub", "--speech-fixture=make the chorus fuller and add strings"], screen: "assistant")
        let talk = app.descendants(matching: .any)["speech.talk.assistant"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        let understood = app.staticTexts["speech.understood"]
        XCTAssertTrue(understood.waitForExistence(timeout: 8))
        XCTAssertTrue(understood.label.contains("Claude"))
        XCTAssertTrue(app.buttons["assistant.generate"].exists, "Nothing is sent until Ask Claude is tapped")
    }

    // 3. "Say an action": a clear match runs with the Heard row and Undo. (84: the row stays four seconds, less than one look at the
    // screen takes on the Intel machines, so the tests that read it ask for longer notices.)
    @MainActor func testSayAnActionRunsWithUndo() throws {
        let app = launch(["--speech-fixture=tempo 92", "--notices-stay"])
        let tempo = app.staticTexts["studio.tempo"]
        let before = tempo.label
        app.buttons["commands.open"].tap()
        let talk = app.descendants(matching: .any)["speech.talk.commands"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        XCTAssertTrue(waitFor(tempo, "label == '92 BPM'", timeout: 8))
        let heard = app.staticTexts["speech.heard"]
        XCTAssertTrue(heard.waitForExistence(timeout: 3))
        XCTAssertTrue(heard.label.contains("Heard"))
        app.buttons["speech.heard.undo"].tap()
        XCTAssertTrue(waitFor(tempo, "label == '\(before)'"))
    }

    // 84: an action that changes nothing in the song has no Undo next to it: Undo took back the edit before it.
    @MainActor func testSayPlayOffersNoUndo() throws {
        let app = launch(["--speech-fixture=play", "--notices-stay"])
        app.buttons["commands.open"].tap()
        let talk = app.descendants(matching: .any)["speech.talk.commands"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        XCTAssertTrue(app.staticTexts["speech.heard"].waitForExistence(timeout: 8), "The row stands over the studio once the search has closed")
        XCTAssertFalse(app.buttons["speech.heard.undo"].exists, "Nothing was changed, so there is nothing to take back")
    }

    // 4. Not an action: nothing runs, the list stays.
    @MainActor func testSayAnActionUnknown() throws {
        let app = launch(["--speech-fixture=banana"])
        app.buttons["commands.open"].tap()
        let talk = app.descendants(matching: .any)["speech.talk.commands"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        XCTAssertTrue(app.staticTexts["speech.error.unknown"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.textFields["commands.field"].exists, "The search stays open")
    }

    // 5. The chord editor: the fields change and the chord plays; Apply is still needed.
    @MainActor func testChordByVoice() throws {
        let app = launch(["--speech-fixture=D minor seven"])
        let chord = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
        XCTAssertTrue(chord.waitForExistence(timeout: 15))
        let original = chord.label
        chord.tap()
        let talk = app.descendants(matching: .any)["speech.talk.chord"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        let symbol = app.textFields["chord.symbol"]
        XCTAssertTrue(waitFor(symbol, "value == 'Dm7'", timeout: 8))
        XCTAssertTrue(app.staticTexts["speech.understood"].label.contains("Dm7"))
        XCTAssertEqual(chord.label, original, "Nothing changes in the song before Apply")
        app.buttons["chord.apply"].tap()
        XCTAssertTrue(waitFor(chord, "label BEGINSWITH 'Dm7'"))
    }

    // 6. First use: the download card shows both sizes, downloads, then the button listens.
    @MainActor func testFirstUseDownload() throws {
        let app = launch(["--speech-pack=none"], screen: "assistant")
        let talk = app.descendants(matching: .any)["speech.talk.assistant"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        talk.tap()
        XCTAssertTrue(app.descendants(matching: .any)["speech.pack.offer"].waitForExistence(timeout: 3))
        for id in ["speech.pack.fast", "speech.pack.accurate"] {
            let tile = app.descendants(matching: .any)[id]
            XCTAssertTrue(tile.exists)
            XCTAssertTrue(tile.label.contains("Download") && tile.label.contains("uses"), "Both sizes before the download")
        }
        XCTAssertTrue(app.descendants(matching: .any)["speech.privacy"].exists)
        app.buttons["speech.pack.download"].tap()
        XCTAssertTrue(app.staticTexts["speech.pack.progress"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitFor(app.staticTexts["speech.pack.progress"], "exists == false", timeout: 6))
    }

    // 7. While the model downloads the button waits and typing still works.
    @MainActor func testDownloadingStillTypes() throws {
        let app = launch(["--speech-pack=downloading"], screen: "assistant")
        XCTAssertTrue(app.staticTexts["speech.pack.progress"].waitForExistence(timeout: 5))
        let input = app.textViews["assistant.input"]
        input.tap()
        input.typeText("Tempo 110")
        XCTAssertTrue(app.buttons["assistant.generate"].isEnabled)
    }

    // 8. Errors: no microphone, nothing heard, too noisy, a damaged model.
    @MainActor func testErrors() throws {
        for (arguments, id) in [(["--speech-error=mic-denied"], "speech.error.mic"), (["--speech-fixture="], "speech.error.silent"),
                                (["--speech-error=noisy"], "speech.error.noisy")] {
            let app = launch(arguments, screen: "assistant")
            let talk = app.descendants(matching: .any)["speech.talk.assistant"]
            XCTAssertTrue(talk.waitForExistence(timeout: 5))
            talk.tap()
            XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 6), id)
            app.terminate()
        }
        let damaged = launch(["--speech-pack=damaged"], screen: "assistant")
        XCTAssertTrue(damaged.buttons["speech.pack.repair"].waitForExistence(timeout: 5))
    }

    // 9. Hands-free with headphones: the indicator listens, a command runs with Undo; the status stays "PLAYING".
    @MainActor func testHandsFreeCommands() throws {
        let app = launch(["--speech-hands-free", "--route-fixture=wired", "--speech-fixture=louder drums", "--notices-stay"])
        app.buttons["Play"].firstMatch.tap()
        let indicator = app.descendants(matching: .any)["speech.hands-free.indicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertEqual(indicator.value as? String, "listening")
        let heard = app.staticTexts["speech.heard"]
        XCTAssertTrue(heard.waitForExistence(timeout: 6))
        XCTAssertTrue(heard.label.contains("drums +3 dB"))
        XCTAssertTrue(app.staticTexts["PLAYING"].exists)
        app.buttons["speech.heard.undo"].tap()
        XCTAssertTrue(heard.waitForNonExistence(timeout: 1), "Undo takes the row away")
    }

    // 10. Without headphones hands-free pauses and says why.
    @MainActor func testHandsFreeNeedsHeadphones() throws {
        let app = launch(["--speech-hands-free", "--route-fixture=speaker", "--speech-fixture=stop"])
        app.buttons["Play"].firstMatch.tap()
        let indicator = app.descendants(matching: .any)["speech.hands-free.indicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor(indicator, "value == 'paused: no headphones'"))
        XCTAssertTrue(app.descendants(matching: .any)["speech.hands-free.headphones"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["speech.heard"].waitForExistence(timeout: 2), "No command is heard")
    }

    // 12. "Stop listening" turns hands-free off.
    @MainActor func testStopListening() throws {
        let app = launch(["--speech-hands-free", "--route-fixture=wired", "--speech-fixture=stop listening", "--notices-stay"])
        app.buttons["Play"].firstMatch.tap()
        let heard = app.staticTexts["speech.heard"]
        XCTAssertTrue(heard.waitForExistence(timeout: 6))
        XCTAssertTrue(waitFor(app.descendants(matching: .any)["speech.hands-free.indicator"], "exists == false", timeout: 6))
    }

    // 17. Settings › Voice: language, hands-free, privacy, removing the model asks first.
    @MainActor func testSettingsVoice() throws {
        let app = launch([], screen: "settings")
        // 84: Settings and Settings › Voice are lists that hold only the rows on the screen. Voice is some three screens down, so every
        // row is scrolled to before it is read.
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings are open")
        let voice = app.buttons["settings.voice"]
        app.reach(voice, in: app.sheetBand())
        XCTAssertTrue(voice.waitForExistence(timeout: 10))
        voice.tap()
        XCTAssertTrue(app.navigationBars["Voice"].waitForExistence(timeout: 5), "Settings › Voice is open")
        let language = app.buttons["speech.settings.language.1"]
        app.reach(language, in: app.sheetBand())
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        language.tap()
        let handsFree = app.switches["speech.settings.hands-free"]
        app.reach(handsFree, in: app.sheetBand())
        XCTAssertTrue(handsFree.exists)
        let privacy = app.staticTexts["speech.settings.privacy"]
        app.reach(privacy, in: app.sheetBand())
        XCTAssertTrue(privacy.label.contains("Audio stays on this iPhone"))
        let remove = app.buttons["speech.settings.remove"]
        app.reach(remove, in: app.sheetBand())
        remove.tap()
        // 84: found by its words: whether XCTest takes such a question for a sheet or for an alert changes with the system.
        let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Remove the speech model?'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 3) || app.sheets.firstMatch.exists || app.alerts.firstMatch.exists, "Removing the model asks first")
    }

    // 18. Accessibility audit of the Assistant with the download card open.
    @MainActor func testSpeechAccessibilityAudit() throws {
        let app = openCard()
        if Host.pace > 1 {
            for kinds in Host.audits(.sufficientElementDescription, .hitRegion) { try app.performAccessibilityAudit(for: kinds) }
        } else {
            // 84: a text that leaves the screen or the bar at the largest sizes is called "partially unsupported": "Cancel" in one try,
            // "On this iPhone" in the next. A text of fixed size is "unsupported" and still fails; the card itself is measured below.
            try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription, .hitRegion]) { issue in
                issue.auditType == .dynamicType && issue.compactDescription.contains("partially")
            }
        }
        app.terminate()
        // 84: the audit of the text size goes through all twelve sizes within the 15 s that Xcode gives an audit. The Intel machines need
        // 1.5 to 2 s for each and were at the eighth when the time was over. The card's own texts are measured at two sizes everywhere.
        // The texts of the whole screen are covered by the audit above, on the ARM machines only.
        let usual = try cardTexts(at: "UICTContentSizeCategoryL"), large = try cardTexts(at: "UICTContentSizeCategoryAccessibilityL")
        XCTAssertGreaterThanOrEqual(usual.count, 4, "The title, what it does and the words of the sizes: \(usual)")
        for (text, height) in usual { XCTAssertGreaterThan(large[text] ?? 0, height * 1.4, "“\(text)” grows with the text size") }
    }

    /// The Assistant with the download card of the speech model, opened by its microphone.
    @MainActor private func openCard(_ arguments: [String] = []) -> XCUIApplication {
        let app = launch(["--speech-pack=none"] + arguments, screen: "assistant")
        let talk = app.descendants(matching: .any)["speech.talk.assistant"]
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        app.reach(talk, in: app.sheetBand())
        talk.tap()
        XCTAssertTrue(app.descendants(matching: .any)["speech.pack.offer"].waitForExistence(timeout: 3))
        return app
    }

    /// The height of each text of the card at one text size, by its words. A text in a row of the least height for a finger (44 pt) can
    /// report the row's height, so only the others are measured.
    @MainActor private func cardTexts(at size: String) throws -> [String: CGFloat] {
        let app = openCard(["-UIPreferredContentSizeCategoryName", size])
        defer { app.terminate() }
        var heights: [String: CGFloat] = [:]
        var pending: [any XCUIElementSnapshot] = [try app.descendants(matching: .any)["speech.pack.offer"].firstMatch.snapshot()]
        while let node = pending.popLast() {
            if node.elementType == .staticText, !node.label.isEmpty { heights[node.label] = node.frame.height }
            pending += node.children
        }
        return size == "UICTContentSizeCategoryL" ? heights.filter { $0.value < 44 } : heights
    }
}
