import XCTest

/// These tests use actual iOS consent and the configured host HAL. They never
/// inject PCM, recognition results, authorization decisions or proposals.
final class AuthorizedMicrophoneTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        // 59: the granted-Speech dictation case is gone with Apple speech recognition;
        // microphone capture for our own DSP (voice to MIDI) is still checked here.
        executionTimeAllowance = 240
    }

    @MainActor func testOutputOnlyFirstConsentCapturesActualCAFAndRetainsKernel() throws {
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        var permitRequest = false
        var earlyRequest = false
        var grantedPrompt = false
        func handle(_ alert: XCUIElement) -> Bool {
            let description = alertDescription(alert)
            guard description.localizedCaseInsensitiveContains("microphone") else { return false }
            if !permitRequest {
                earlyRequest = true
                return tapFirst(["Don’t Allow", "Don't Allow"], in: alert)
            }
            grantedPrompt = true
            return tapFirst(["Allow", "OK"], in: alert)
        }
        let monitor = addUIInterruptionMonitor(withDescription: "Real first microphone consent after output-only playback") { handle($0) }
        defer {
            app.terminate()
            app.resetAuthorizationStatus(for: .microphone)
            removeUIInterruptionMonitor(monitor)
        }
        launch(app, arguments: ["--audio-runtime-qa", "--audio-runtime-output-privacy", "--audio-runtime-pace", String(Host.pace), "--device-output-startup"])
        let result = app.staticTexts["audio.runtime.result"]
        waitForResult(result, app: app, springboard: springboard, states: ["READY", "FAIL"], timeout: 20, handle: handle)
        let privacyText = app.staticTexts["audio.runtime.details"].label
        keep(privacyText, name: "AuthorizedInput-output-only-before-consent")
        XCTAssertFalse(earlyRequest)
        XCTAssertEqual(result.label, "READY", privacyText)
        let privacy = try object(privacyText)
        XCTAssertEqual(privacy["permissionBefore"] as? String, "undetermined")
        XCTAssertEqual(privacy["permissionAfter"] as? String, "undetermined")
        XCTAssertEqual(privacy["inputPriming"] as? String, "outputOnly")
        XCTAssertEqual(privacy["inputPrimedAtStartup"] as? Bool, false)
        XCTAssertEqual(privacy["inputConfigured"] as? Bool, false)
        XCTAssertEqual(privacy["inputTransitionCount"] as? Int, 0)
        XCTAssertEqual(privacy["inputRetirementCount"] as? Int, 0)
        XCTAssertEqual(privacy["currentGraphHasInputNode"] as? Bool, false)
        XCTAssertEqual(privacy["activeAudioGraphCount"] as? Int, 1)
        XCTAssertEqual(privacy["softwareOutputPrivacyVerified"] as? Bool, true)
        XCTAssertEqual(privacy["referenceEngineKernelRetained"] as? Bool, true)
        XCTAssertEqual(privacy["outputEngineRunning"] as? Bool, true)
        XCTAssertGreaterThan(privacy["outputClockFramesAdvanced"] as? Int ?? 0, 0)
        XCTAssertGreaterThan(privacy["observedOutputPeak"] as? Double ?? 0, 0.0001)
        let process = try XCTUnwrap(privacy["processIdentifier"] as? Int)
        let start = app.buttons["audio.runtime.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isHittable)
        permitRequest = true
        start.tap()
        waitForResult(result, app: app, springboard: springboard, states: ["PASS", "FAIL", "UNAVAILABLE"], timeout: 35, handle: handle)
        let capturedText = app.staticTexts["audio.runtime.details"].label
        keep(capturedText, name: "AuthorizedInput-output-only-real-CAF-first-transition")
        XCTAssertFalse(earlyRequest)
        XCTAssertTrue(grantedPrompt, "The real iOS recording prompt must be observed and accepted after Start")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(result.label, "PASS", capturedText)
        let captured = try object(capturedText)
        XCTAssertEqual(captured["inputPriming"] as? String, "outputOnly")
        XCTAssertEqual(captured["inputPrimedAtStartup"] as? Bool, false)
        XCTAssertEqual(captured["inputConfigured"] as? Bool, true)
        XCTAssertEqual(captured["inputConfiguredDuringCapture"] as? Bool, true)
        XCTAssertEqual(captured["inputNodeAttachedDuringCapture"] as? Bool, true)
        XCTAssertEqual(captured["inputTransitionCount"] as? Int, 1)
        let transition = try XCTUnwrap(captured["inputTransitionMilliseconds"] as? Double)
        XCTAssertTrue(transition.isFinite)
        XCTAssertGreaterThan(transition, 0)
        XCTAssertEqual(captured["inputRetirementCount"] as? Int, 1)
        let retirement = try XCTUnwrap(captured["inputRetirementMilliseconds"] as? Double)
        XCTAssertTrue(retirement.isFinite)
        XCTAssertGreaterThan(retirement, 0)
        XCTAssertEqual(captured["currentGraphHasInputNode"] as? Bool, false)
        XCTAssertEqual(captured["retiredInputGraphStopped"] as? Bool, true)
        XCTAssertEqual(captured["activeAudioGraphCount"] as? Int, 1)
        XCTAssertGreaterThan(captured["postRetirementClockFramesAdvanced"] as? Int ?? 0, 0)
        XCTAssertEqual(captured["sameEngine"] as? Bool, false)
        XCTAssertEqual(captured["sameEngineAndKernel"] as? Bool, false)
        XCTAssertEqual(captured["permissionBeforeCapture"] as? String, "undetermined")
        XCTAssertEqual(captured["permissionAfterCapture"] as? String, "granted")
        XCTAssertEqual(captured["physicalDropoutAbsenceVerified"] as? Bool, false)
        XCTAssertEqual(captured["physicalMicrophoneIndicatorVerified"] as? Bool, false)
        for key in ["sameKernel", "sameSampleRate", "sameMIDIHub", "projectUnchangedBeforeApply", "backingClockAdvanced", "storedSourceMatches", "storedProjectReopened", "oneUndoRestoresBaseline", "redoRestoresExactSourceAndNotes", "sourceUnchangedAfterReview"] {
            XCTAssertEqual(captured[key] as? Bool, true, key)
        }
        let cold = try XCTUnwrap(captured["coldFirstUse"] as? [String: Any])
        XCTAssertEqual(cold["sameProcess"] as? Bool, true)
        XCTAssertEqual(cold["processIdentifier"] as? Int, process)
        XCTAssertEqual(cold["phaseOneEngineKernelRetained"] as? Bool, false)
        XCTAssertEqual(cold["phaseOneEngineRetained"] as? Bool, false)
        XCTAssertEqual(cold["phaseOneKernelRetained"] as? Bool, true)
        XCTAssertEqual(cold["inputGraphRetired"] as? Bool, true)
        XCTAssertEqual(cold["referenceReusedWithoutPreparation"] as? Bool, true)
        let source = try XCTUnwrap(captured["source"] as? [String: Any])
        XCTAssertEqual(source["origin"] as? String, "microphone")
        XCTAssertEqual(source["sampleRate"] as? Double, 48000)
        XCTAssertEqual((source["sha256"] as? String)?.count, 64)
        XCTAssertGreaterThan(captured["sourceFrames"] as? Int ?? 0, 0)
        XCTAssertLessThanOrEqual(captured["sourceFrames"] as? Int ?? .max, 144000)
        XCTAssertGreaterThan(captured["sourcePeak"] as? Double ?? 0, 0.001)
        let detected = try XCTUnwrap(captured["detectedPitches"] as? [Int])
        let reviewed = try XCTUnwrap(captured["reviewedPitches"] as? [Int])
        XCTAssertFalse(detected.isEmpty)
        XCTAssertEqual(detected.count, reviewed.count)
        XCTAssertNotEqual(detected.first, reviewed.first)
        let timing = try XCTUnwrap(captured["outputHostTiming"] as? [String: Any])
        let baseline = try XCTUnwrap(captured["outputHostTimingBaseline"] as? [String: Any])
        XCTAssertEqual(timing["epoch"] as? Int, baseline["epoch"] as? Int)
        XCTAssertGreaterThan(timing["callbacks"] as? Int ?? 0, baseline["callbacks"] as? Int ?? .max)
        XCTAssertNotNil(timing["maxExcessNanoseconds"])
        // Input activation and retirement deliberately hand off I/O. The
        // configured-input flag records historical capture readiness; attached
        // nodes prove the current graph has no input. Measured callback gaps
        // and retained musical state do not imply uninterrupted speakers.
        XCTAssertLessThan(captured["maximumPhaseErrorTicks"] as? Double ?? .infinity, 128)
    }

    @MainActor private func launch(_ app: XCUIApplication, arguments: [String]) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--uitesting", "--runtime-trace", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.keepLogQuiet(); app.launch()
    }

    @MainActor private func waitForResult(_ result: XCUIElement, app: XCUIApplication, springboard: XCUIApplication, states: Set<String>, timeout: TimeInterval, handle: (XCUIElement) -> Bool) {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        while Date() < deadline {
            for alert in springboard.alerts.allElementsBoundByIndex { _ = handle(alert) }
            if result.exists && states.contains(result.label) { return }
            if app.state == .notRunning { XCTFail("Native process exited before its actual input receipt"); return }
            // Every look holds the app's main actor, where the check runs: on a slow host for seconds.
            RunLoop.current.run(until: Date().addingTimeInterval(Host.pace > 1 ? 2 : 0.1))
        }
        XCTFail("Native input result did not reach \(states.sorted()) in \(timeout) seconds")
    }

    @MainActor private func alertDescription(_ alert: XCUIElement) -> String {
        ([alert.label] + alert.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
    }

    @MainActor private func tapFirst(_ titles: [String], in alert: XCUIElement) -> Bool {
        for title in titles where alert.buttons[title].exists { alert.buttons[title].tap(); return true }
        return false
    }

    @MainActor private func wait(_ element: XCUIElement, timeout: TimeInterval, condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("Expected actual UI state did not settle within \(timeout) seconds for \(element)")
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication, upward: Bool = true) {
        let scroll = app.scrollViews["assistant.review-scroll"]
        let appFrame = app.frame
        for _ in 0..<7 {
            let viewport = scroll.frame.intersection(appFrame)
            let frame = element.frame
            if frame.minY >= viewport.minY + 8 && frame.maxY <= viewport.maxY - 8 && element.isHittable { return }
            let targetAbove = frame.height > 0 && frame.minY < viewport.minY + 8
            let targetBelow = frame.height > 0 && frame.maxY > viewport.maxY - 8
            if targetAbove { scroll.swipeDown() }
            else if targetBelow || upward { scroll.swipeUp() }
            else { scroll.swipeDown() }
        }
        XCTFail("The actual Assistant control was not fully visible: \(element.identifier)")
    }

    @MainActor private func replace(_ field: XCUIElement, with value: String) {
        field.tap()
        if let current = field.value as? String, !current.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)) }
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
    }

    @MainActor private func trace(_ element: XCUIElement) -> String { (element.value as? String ?? "").components(separatedBy: "\n").first ?? "" }

    private func traceValue(_ key: String, in value: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: "(?:^|[ |])" + NSRegularExpression.escapedPattern(for: key) + "=([^ |\\n]+)"), let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)), let range = Range(match.range(at: 1), in: value) else { return nil }
        return String(value[range])
    }

    private func object(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(text.data(using: .utf8))) as? [String: Any])
    }

    private func json(_ value: [String: Any]) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self) }

    private func keep(_ text: String, name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
