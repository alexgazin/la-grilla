import XCTest

/// Real UI and persistence regressions for the first physical-device report.
/// Output ordering and unavailable-audio fault probes remain Simulator software
/// observations; they do not establish physical routing or human speech quality.
final class DeviceRecoveryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    @MainActor private func launch(screen: String = "grid", arguments: [String] = [], resetMicrophone: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        if resetMicrophone { app.resetAuthorizationStatus(for: .microphone) }
        app.launchArguments = ["--uitesting", "--runtime-trace", "--screen", screen,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.keepLogQuiet(); app.launch()
        let initial = screen == "assistant" ? app.navigationBars["Claude"] : app.buttons["perform.transport"]
        XCTAssertTrue(initial.waitForExistence(timeout: 15))
        return app
    }

    @MainActor func testOutputOnlyStartupAndPlaybackNavigationKeepTheSameGraph() throws {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .microphone)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var microphoneAlertObserved = false
        func rejectUnexpectedMicrophonePrompt(_ alert: XCUIElement) -> Bool {
            let text = ([alert.label] + alert.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
            guard text.localizedCaseInsensitiveContains("microphone") else { return false }
            microphoneAlertObserved = true
            for title in ["Don’t Allow", "Don't Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        let monitor = addUIInterruptionMonitor(withDescription: "Output startup must not request microphone") {
            rejectUnexpectedMicrophonePrompt($0)
        }
        defer {
            app.terminate()
            app.resetAuthorizationStatus(for: .microphone)
            removeUIInterruptionMonitor(monitor)
        }
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--screen", "grid",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        let transport = app.buttons["perform.transport"]
        XCTAssertTrue(transport.waitForExistence(timeout: 15))
        for alert in springboard.alerts.allElementsBoundByIndex { _ = rejectUnexpectedMicrophonePrompt(alert) }
        wait(transport, timeout: 8) {
            let current = self.currentTrace(transport)
            return current.contains("engineRunning=true") && current.contains("inputPriming=outputOnly")
                && current.contains("inputPrimed=false") && current.contains("error=none")
        }
        XCTAssertFalse(microphoneAlertObserved)
        XCTAssertFalse(app.alerts["La Grilla"].exists)
        let kernel = try XCTUnwrap(number("kernel", in: currentTrace(transport)))
        let initialClock = try XCTUnwrap(number("actualClock", in: currentTrace(transport)))
        app.buttons["Play"].tap()
        wait(transport, timeout: 8) {
            let current = self.currentTrace(transport)
            return current.contains("actualPlaying=1") && (self.number("actualClock", in: current) ?? 0) > initialClock
        }
        var previousClock = try XCTUnwrap(number("actualClock", in: currentTrace(transport)))
        for tab in ["Jam", "Mixer", "Grid"] {
            app.buttons[tab].tap()
            wait(transport, timeout: 8) {
                let current = self.currentTrace(transport)
                return current.contains("engineRunning=true") && current.contains("actualPlaying=1")
                    && self.number("kernel", in: current) == kernel
                    && (self.number("actualClock", in: current) ?? 0) > previousClock
            }
            previousClock = try XCTUnwrap(number("actualClock", in: currentTrace(transport)))
            for alert in springboard.alerts.allElementsBoundByIndex { _ = rejectUnexpectedMicrophonePrompt(alert) }
        }
        XCTAssertFalse(microphoneAlertObserved)
        XCTAssertTrue(currentTrace(transport).contains("inputPrimed=false"))
        keepReport(currentTrace(transport), name: "DeviceRecovery-output-only-software-trace")
        keepScreenshot("DeviceRecovery-output-only-grid-playing")
        app.buttons["Stop"].tap()
        wait(transport) { self.currentTrace(transport).contains("actualPlaying=0") }
    }

    /// 59 · Voice dictation (Apple Speech) is gone: the Assistant has no microphone control,
    /// asks for no microphone or speech permission, and a typed command still reviews,
    /// applies and undoes once.
    @MainActor func testAssistantHasNoDictationAndTypedCommandsStillWork() {
        let app = launch(screen: "assistant", resetMicrophone: true)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var permissionPrompts: [String] = []
        func recordCapturePrompt(_ alert: XCUIElement) -> Bool {
            let text = ([alert.label] + alert.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
            guard text.localizedCaseInsensitiveContains("speech") || text.localizedCaseInsensitiveContains("microphone") else { return false }
            permissionPrompts.append(text)
            for title in ["Don’t Allow", "Don't Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        let monitor = addUIInterruptionMonitor(withDescription: "The Assistant must not ask for capture permissions") {
            recordCapturePrompt($0)
        }
        defer {
            app.terminate()
            app.resetAuthorizationStatus(for: .microphone)
            removeUIInterruptionMonitor(monitor)
        }
        XCTAssertFalse(app.buttons["assistant.dictate"].exists, "No dictation button")
        XCTAssertFalse(app.buttons["assistant.dictation-stop"].exists, "No dictation Stop button")
        XCTAssertFalse(app.staticTexts["assistant.dictation-error"].exists)
        XCTAssertTrue(app.buttons["assistant.examples"].exists, "Examples stay")
        XCTAssertTrue(app.buttons["assistant.language.en"].exists, "The examples language stays")
        for alert in springboard.alerts.allElementsBoundByIndex { _ = recordCapturePrompt(alert) }
        let input = app.textViews["assistant.input"]
        revealFully(input, in: app, upward: false)
        XCTAssertTrue(input.isEnabled)
        replaceText(input, with: "tempo 108")
        let generate = app.buttons["assistant.generate"]
        revealFully(generate, in: app)
        XCTAssertTrue(generate.isEnabled)
        generate.tap()
        let apply = app.buttons["assistant.apply"]
        revealFully(apply, in: app)
        XCTAssertTrue(app.staticTexts["108 BPM"].exists)
        keepScreenshot("DeviceRecovery-typed-command-without-dictation")
        apply.tap()
        wait(app.navigationBars["Claude"]) { !app.navigationBars["Claude"].exists }
        let tempo = app.staticTexts["studio.tempo"]
        XCTAssertTrue(tempo.waitForExistence(timeout: 5))
        XCTAssertEqual(tempo.label, "108 BPM")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertEqual(tempo.label, "120 BPM")
        for alert in springboard.alerts.allElementsBoundByIndex { _ = recordCapturePrompt(alert) }
        XCTAssertEqual(permissionPrompts, [], "Typing a command never asks for the microphone or speech recognition")
    }

    @MainActor func testUnavailableAudioDoesNotBlockProjectCreateSaveReopenAndMIDIExport() {
        let storeID = UUID().uuidString
        let app = launch(arguments: ["--audio-unavailable", "--project-store-id", storeID])
        let transport = app.buttons["perform.transport"]
        XCTAssertTrue(currentTrace(transport).contains("qaAudioUnavailable=true"))
        XCTAssertFalse(app.alerts["La Grilla"].exists, "Audio failure must not cover the usable document editor")
        let audioError = app.staticTexts["Audio could not start. Check the audio route and retry."]
        XCTAssertTrue(audioError.exists)
        app.buttons["Projects"].tap()
        XCTAssertTrue(app.buttons["project.new"].waitForExistence(timeout: 5))
        app.buttons["project.new"].tap()
        // The name section sits below "Track in a minute" and "Start with a beat" (build 54).
        XCTAssertTrue(app.navigationBars["New project"].waitForExistence(timeout: 5))
        let name = app.textFields["project.name"]
        for _ in 0..<5 { if name.exists && name.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Offline recovery")
        app.buttons["project.create"].tap()
        // 85: the project is written and opened behind "Creating project…", 14 to 18 seconds on the Intel machines.
        wait(app.navigationBars["New project"], timeout: Host.pace > 1 ? 15 : 5) { !app.navigationBars["New project"].exists }
        XCTAssertTrue(app.staticTexts["Offline recovery"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["project.create-error"].exists)
        let chord = firstChord(in: app)
        XCTAssertTrue(chord.waitForExistence(timeout: 5))
        // 84: with the audio error on top, the first bar of an empty song starts under the "No notes yet" card, behind the tools and the
        // position slider: the band ends at the transport below them, so the tap met the slider's row.
        app.reach(chord, above: app.buttons["notes.open"].firstMatch)
        chord.tap()
        // 57: an empty bar opens quick chord entry on the Grid; its "More chords" opens the full editor.
        let more = app.buttons["grid.quick.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "The new project's empty bar opens quick chord entry")
        more.tap()
        let symbol = app.textFields["chord.symbol"]
        XCTAssertTrue(symbol.waitForExistence(timeout: 5))
        replaceText(symbol, with: "Cmaj7")
        app.buttons["chord.set-symbol"].tap()
        XCTAssertEqual(symbol.value as? String, "Cmaj7")
        app.buttons["Apply"].tap()
        wait(app.navigationBars["Edit chord"]) { !app.navigationBars["Edit chord"].exists }
        wait(chord) { chord.exists && chord.label.contains("Cmaj7") }
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Saved on this iPhone'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts["La Grilla"].exists)
        keepScreenshot("DeviceRecovery-injected-audio-failure-edited-project")
        app.terminate()
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Offline recovery"].exists)
        XCTAssertTrue(currentTrace(transport).contains("qaAudioUnavailable=true"))
        XCTAssertTrue(chord.waitForExistence(timeout: 5))
        app.reach(chord, in: app.studioBand())
        chord.tap()
        XCTAssertTrue(symbol.waitForExistence(timeout: 5))
        XCTAssertEqual(symbol.value as? String, "Cmaj7", "A fresh Session must load the actual saved project and chord")
        app.buttons["Cancel"].tap()
        wait(app.navigationBars["Edit chord"]) { !app.navigationBars["Edit chord"].exists }
        app.buttons["export.open"].tap()
        XCTAssertTrue(app.buttons["format.midi"].waitForExistence(timeout: 5))
        app.buttons["export.confirm"].tap()
        let share = app.otherElements["ActivityListView"]
        XCTAssertTrue(share.waitForExistence(timeout: 15) || app.buttons["Copy"].exists
                      || app.buttons["Save to Files"].exists || app.staticTexts["Save to Files"].exists)
        XCTAssertFalse(app.staticTexts["export.error"].exists)
        keepReport("Fault injected: --audio-unavailable\nReal store namespace: \(storeID)\nFresh-session project: Offline recovery\nReopened chord: Cmaj7\nSystem MIDI share offered: true\nPhysical audio unavailable acceptance: false",
                   name: "DeviceRecovery-injected-audio-failure-persistence")
        keepScreenshot("DeviceRecovery-injected-audio-failure-midi-share")
    }

    @MainActor func testLocalJazzReviewAppliesAndUndoesOnceWithoutClaude() throws {
        // This journey opens the chord editor twice after a real Apply and Undo.
        // On a loaded Simulator the original two minutes expired during Apply.
        executionTimeAllowance = 300
        let app = launch(arguments: ["--device-output-startup"])
        let chord = firstChord(in: app)
        XCTAssertTrue(chord.exists || chord.waitForExistence(timeout: 5))
        let initial = try jazzPhase(app)
        let original = try XCTUnwrap(initial.firstChord?.label)
        XCTAssertEqual(initial.undo?.isEnabled, false)
        app.buttons["assistant.open"].tap()
        XCTAssertTrue(app.navigationBars["Claude"].waitForExistence(timeout: 5))
        // 59: no key and no fixture: Claude is not connected; an exact command still works here.
        XCTAssertEqual(app.staticTexts["assistant.ai-status"].value as? String, "notConnected")
        chooseExample("assistant.example.jazzify", in: app)
        let generate = app.buttons["assistant.generate"]
        revealJazzControl(generate, identifier: "assistant.generate", in: app)
        generate.tap()

        let before = app.staticTexts["assistant.harmony.before.0.0"]
        revealJazzControl(before, identifier: "assistant.harmony.before.0.0", type: .staticText, in: app)
        let reviewed = try jazzPhase(app)
        // 66: the engine label is sentence case ("On this iPhone" or "Claude"), read by its identifier
        // because "Claude" is also the sheet's title.
        XCTAssertEqual(reviewed.element("assistant.engine", type: .staticText)?.label, "On this iPhone")
        XCTAssertNotEqual(reviewed.element("assistant.engine", type: .staticText)?.label, "Claude")
        XCTAssertNil(reviewed.element("assistant.claude-connect", type: .other), "An exact command needs no Claude")
        revealJazzControl(before, identifier: "assistant.harmony.before.0.0", type: .staticText, in: app)
        let proposed = try jazzPhase(app)
        XCTAssertEqual(proposed.element("assistant.harmony.before.0.0", type: .staticText)?.label, "C")
        XCTAssertEqual(proposed.element("assistant.harmony.after.0.0", type: .staticText)?.label, "Cmaj9")
        keepScreenshot("DeviceRecovery-unavailable-ai-local-harmony-review")
        let apply = app.buttons["assistant.apply"]
        revealJazzControl(apply, identifier: "assistant.apply", in: app)
        apply.tap()
        wait(app.navigationBars["Claude"]) { !app.navigationBars["Claude"].exists }
        wait(chord) { chord.isHittable }
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.isEnabled)
        chord.tap()
        let symbol = app.textFields["chord.symbol"]
        XCTAssertTrue(symbol.waitForExistence(timeout: 5))
        XCTAssertEqual(symbol.value as? String, "Cmaj9")
        app.buttons["Cancel"].tap()
        wait(app.navigationBars["Edit chord"]) { !app.navigationBars["Edit chord"].exists }
        undo.tap()
        let restored = try jazzPhase(app)
        XCTAssertEqual(restored.undo?.isEnabled, false)
        XCTAssertEqual(restored.firstChord?.label, original)
        chord.tap()
        XCTAssertTrue(symbol.waitForExistence(timeout: 5))
        XCTAssertEqual(symbol.value as? String, "C")
    }

    /// 59 · A new song asked without Claude: the card says how to connect, and the offline
    /// builder still reads the words on this iPhone.
    @MainActor func testNewSongWithoutClaudeOffersTheOfflineBuilder() {
        let app = launch(screen: "assistant")
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Create jazz hip hop old school")
        let review = app.buttons["assistant.generate"]
        revealFully(review, in: app)
        review.tap()
        let offline = app.buttons["assistant.claude-offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 8), "Without Claude the offline builder is offered")
        XCTAssertTrue(app.buttons["assistant.claude-settings"].exists, "and how to connect Claude")
        revealFully(offline, in: app)
        offline.tap()
        XCTAssertTrue(app.navigationBars["Build a track"].waitForExistence(timeout: 8))
        let chords = app.textFields["builder.chords"]
        for _ in 0..<6 { if chords.isHittable { break }; app.swipeUp() }
        // 84: the builder writes its own changes every time (a new seed), so they are read, not compared with one line:
        // four chords, a bar each, and jazz ones, none a plain triad.
        let symbols = (chords.value as? String ?? "").split(separator: " ").map(String.init)
        XCTAssertEqual(symbols.count, 4, "Four chords: \(symbols)")
        XCTAssertTrue(symbols.allSatisfy { $0.contains { "679".contains($0) } }, "Jazz chords: \(symbols)")
    }

    /// 59 · A request only Claude can do, without Claude: the card, nothing applied; Commands keep the words.
    @MainActor func testClaudeRequestWithoutClaudeShowsTheCardAndCommandsKeepTheInput() {
        let app = launch(screen: "assistant")
        chooseExample("assistant.example.ai-song", in: app)
        let input = app.textViews["assistant.input"]
        revealFully(input, in: app, upward: false)
        let originalText = input.value as? String
        XCTAssertFalse(originalText?.isEmpty ?? true)
        let status = app.staticTexts["assistant.ai-status"]
        XCTAssertEqual(status.value as? String, "notConnected")
        let generate = app.buttons["assistant.generate"]
        revealFully(generate, in: app)
        generate.tap()
        let card = app.descendants(matching: .any)["assistant.claude-connect"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "The not-connected card")
        XCTAssertFalse(app.buttons["assistant.apply"].exists)
        XCTAssertFalse(app.buttons["ai.apply"].exists)
        let commands = app.buttons["Commands"]
        revealFully(commands, in: app, upward: false)
        commands.tap()
        XCTAssertEqual(input.value as? String, originalText)
        XCTAssertTrue(app.buttons["Commands"].isSelected)
        XCTAssertEqual(status.label, "Commands only: everything stays on this iPhone.")
        XCTAssertFalse(card.exists, "Choosing Commands clears the card")
        XCTAssertFalse(app.staticTexts["assistant.error"].exists)
        keepScreenshot("DeviceRecovery-no-claude-commands-preserve-input")
        app.buttons["Cancel"].tap()
        wait(app.navigationBars["Claude"]) { !app.navigationBars["Claude"].exists }
        XCTAssertEqual(app.staticTexts["studio.tempo"].label, "120 BPM")
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
    }

    @MainActor private func firstChord(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.chord.'")).firstMatch
    }

    @MainActor private func currentTrace(_ transport: XCUIElement) -> String {
        (transport.value as? String ?? "").components(separatedBy: "\n").first ?? ""
    }

    private func number(_ key: String, in text: String) -> UInt64? {
        guard let regex = try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: key) + "=([0-9]+)"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return UInt64(text[range])
    }

    @MainActor private func chooseExample(_ identifier: String, in app: XCUIApplication) {
        let examples = app.buttons["assistant.examples"]
        revealFully(examples, in: app, upward: false)
        examples.tap()
        let example = app.buttons[identifier]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        if !example.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(example.isHittable)
        example.tap()
        wait(app.navigationBars["Examples"]) { !app.navigationBars["Examples"].exists }
    }

    @MainActor private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        let old = field.value as? String ?? ""
        if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    @MainActor private func revealFully(_ element: XCUIElement, in app: XCUIApplication, upward: Bool = true) {
        let scroll = app.scrollViews["assistant.review-scroll"]
        for _ in 0..<10 {
            let viewport = scroll.frame.intersection(app.frame)
            let frame = element.frame
            if element.isHittable, frame.minY >= viewport.minY + 8, frame.maxY <= viewport.maxY - 8 { return }
            // A control whose place is known is scrolled towards; otherwise the given direction.
            let above = frame.height > 0 && frame.minY < viewport.minY + 8
            let below = frame.height > 0 && frame.maxY > viewport.maxY - 8
            if above { scroll.swipeDown() } else if below || upward { scroll.swipeUp() } else { scroll.swipeDown() }
        }
        XCTFail("The actual Assistant control was not fully visible: \(element.identifier)")
    }

    @MainActor private func wait(_ element: XCUIElement, timeout: TimeInterval = 5, condition: () -> Bool) {
        // Evaluate UI state on this actor; do not pass its closure through an
        // Objective-C predicate callback with an unspecified executor contract.
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        // 85: one look on a busy machine can take longer than what was left of the time; the state counts as it is now.
        if condition() { return }
        XCTFail("Expected UI state did not settle within \(timeout * Host.pace) seconds for \(element)")
    }

    private func keepReport(_ text: String, name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation,
                                       uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

// Moved from the retired availability tests (59): Assistant phase helpers shared by UI tests.
extension XCTestCase {
    /// One public hierarchy observation per UI phase. Only short labels and
    /// geometry are read here; full runtime values still use transport.value.
    @MainActor struct JazzPhase {
        let frame:CGRect
        let elements:[any XCUIElementSnapshot]
        func element(_ identifier:String,type:XCUIElement.ElementType)->(any XCUIElementSnapshot)?{
            elements.first{$0.elementType==type && $0.identifier==identifier}
        }
        var firstChord:(any XCUIElementSnapshot)?{elements.first{$0.elementType == .button && $0.identifier.hasPrefix("grid.chord.")}}
        var undo:(any XCUIElementSnapshot)?{elements.first{$0.elementType == .button && $0.label=="Undo"}}
        func hasText(_ label:String)->Bool{elements.contains{$0.elementType == .staticText && $0.label==label}}
    }

    @MainActor func jazzPhase(_ app:XCUIApplication)throws->JazzPhase {
        let root=try app.snapshot()
        var pending:[any XCUIElementSnapshot]=[root],elements:[any XCUIElementSnapshot]=[]
        while let element=pending.popLast(){elements.append(element);pending.append(contentsOf:element.children.reversed())}
        return JazzPhase(frame:root.frame,elements:elements)
    }

    @MainActor func revealJazzControl(_ element:XCUIElement,identifier:String,type:XCUIElement.ElementType = .button,in app:XCUIApplication){
        let scroll=app.scrollViews["assistant.review-scroll"]
        for _ in 0..<8 {
            guard let observed=try? jazzPhase(app)else{XCTFail("Actual Assistant hierarchy is unavailable");return}
            let viewport=observed.element("assistant.review-scroll",type:.scrollView)?.frame.intersection(observed.frame) ?? .null
            let frame=observed.element(identifier,type:type)?.frame ?? .null
            if !frame.isNull,!frame.isEmpty,frame.minY>=viewport.minY+8,frame.maxY<=viewport.maxY-8,element.isHittable{return}
            if !frame.isNull,frame.height>0,frame.minY<viewport.minY+8{scroll.swipeDown()}
            else{scroll.swipeUp()}
        }
        XCTFail("The actual Assistant control was not fully visible: \(identifier)")
    }
}
