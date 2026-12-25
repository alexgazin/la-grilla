import XCTest

/// 84 · The player the tester asked for: a slider to any second and the volume next to the transport, upright and on its side; the same
/// slider and a chip for every part under Claude's draft, which plays on from where it was stopped; and the levels a song gets before
/// Apply (`--levels`), so the draft is as loud as the song it becomes.
final class Build84PlayerUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    @MainActor private func launch(_ screen: String = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString,
                               "--screen", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.keepLogQuiet(); app.launch()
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

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The seconds a slider shows: "0:12 / 1:36" → 12 and 96.
    @MainActor private func seconds(_ slider: XCUIElement) -> (now: Int, total: Int)? {
        let parts = (slider.value as? String ?? "").components(separatedBy: " / ").map { clock -> Int? in
            let values = clock.split(separator: ":").compactMap { Int($0) }
            return values.count == 2 ? values[0] * 60 + values[1] : nil
        }
        guard parts.count == 2, let now = parts[0], let total = parts[1] else { return nil }
        return (now, total)
    }

    /// One field of the runtime trace's first line (`CURRENT | … masterLift=… …`).
    @MainActor private func field(_ key: String, _ app: XCUIApplication) -> String? {
        let line = (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
        return line.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    /// What the trace says of the levels, for a failure's message.
    @MainActor private func levels(_ app: XCUIApplication) -> String {
        let lines = (app.buttons["perform.transport"].value as? String ?? "no trace").components(separatedBy: "\n")
        return ([String(lines[0].prefix(400))] + lines.filter { $0.contains("levels.") }.map { String($0.prefix(60)) }).joined(separator: " ; ")
    }

    /// Scrolls the sheet's list until all of `element` is on screen.
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 {
            if element.exists, element.isHittable, element.frame.maxY < app.frame.maxY - 40 { return }
            app.swipeUp(velocity: .slow)
        }
    }

    // MARK: The first sound

    /// The loop of the first launch, and a track made in a minute, are as loud as a song of the assistant's: they come with their levels.
    @MainActor func testTheFirstLoopAndATrackInAMinuteComeWithTheirLevels() {
        executionTimeAllowance = 900
        let app = launch("grid", ["--first-run", "--levels", "--levels-short", "--sound-defaults=59"])
        XCTAssertTrue(app.descendants(matching: .any)["firstrun.card"].firstMatch.waitForExistence(timeout: 30), "The first run's card")
        XCTAssertTrue(eventually(30) { ![nil, "none"].contains(self.field("masterLift", app)) }, "The first loop is levelled: \(field("masterLift", app) ?? "no trace")")
        XCTAssertTrue(eventually(15) { self.field("actualPlaying", app) == "1" }, "And it plays")
        app.buttons["commands.open"].tap()
        let command = app.textFields["commands.field"]
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        command.tap()
        command.enter("new project")
        let genre = app.buttons["project.track.trap"]
        XCTAssertTrue(genre.waitForExistence(timeout: 10))
        genre.tap()
        let another = app.buttons["quick.another"]
        XCTAssertTrue(another.waitForExistence(timeout: 60), "The new track is on the grid")
        // On a slow machine the levels come after the track, and its card stays.
        XCTAssertTrue(eventually(60) { ![nil, "none"].contains(self.field("masterLift", app)) }, "The track is levelled: \(levels(app))")
        XCTAssertTrue(another.exists, "Its card stays")
        let first = Int(field("revision", app) ?? "") ?? .max
        another.tap()
        // The last track is undone and the next one applied: two revisions.
        XCTAssertTrue(eventually(60) { (Int(self.field("revision", app) ?? "") ?? 0) >= first + 2 && another.exists && another.isEnabled }, "Another one finishes")
        XCTAssertTrue(eventually(60) { ![nil, "none"].contains(self.field("masterLift", app)) }, "So is the next one: \(levels(app))")
        XCTAssertTrue(app.buttons["Undo"].firstMatch.isEnabled)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(eventually { self.field("masterLift", app) == "none" }, "One Undo takes the track and its levels off the new song")
    }

    // MARK: The transport

    /// 85 · The slider stood at the finger's place and then jumped back to one it had passed, when the app was busy as the finger left.
    @MainActor func testTheSliderStaysWhereTheFingerLeftItInABusyApp() throws {
        XCTAssertEqual(try busyDrags(busy: true), [], "The song stands where the finger left the slider")
    }

    /// 85 · The same drags in an app with nothing else to do.
    @MainActor func testTheSliderStaysWhereTheFingerLeftIt() throws {
        XCTAssertEqual(try busyDrags(busy: false), [], "The song stands where the finger left the slider")
    }

    /// 85 · For one run only: slow drags with a rest at the end, and what the system's slider makes of them.
    @MainActor func testWhatTheSystemMakesOfADragThatEndsAtRest() throws {
        let app = launch("grid"), slider = app.sliders["transport.scrubber"]
        XCTAssertTrue(slider.waitForExistence(timeout: 30))
        let total = Double(try XCTUnwrap(seconds(slider)).total)
        for (from, to, speed) in [(0.0, 0.5, XCUIGestureVelocity.slow), (0.5, 0.9, .slow), (0.9, 0.2, .slow), (0.2, 0.8, .fast), (0.8, 0.7, .slow), (0.7, 0.1, .fast)] {
            // The knob stands where the last drag left it, within the slider's own inset.
            let at = Double(seconds(slider)?.now ?? 0) / total
            let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.05 + at * 0.9, dy: 0.5))
            start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: (to - from) * slider.frame.width * 0.9, dy: 0)), withVelocity: speed, thenHoldForDuration: 2)
            RunLoop.current.run(until: Date().addingTimeInterval(4 * Host.pace))
            print("rest: from \(from) to \(to), ends at \(String(describing: slider.value)), width \(slider.frame.width)")
        }
        let lines = (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").filter { $0.contains("s slider ") }
        print(lines.compactMap { $0.components(separatedBy: " | ").first }.joined(separator: "\n"))
    }

    /// Drags from end to end, if asked in an app that is held up; what the slider said, and the drags that ended somewhere else.
    @MainActor private func busyDrags(busy: Bool) throws -> [String] {
        let app = launch("grid", busy ? ["--busy-sliders"] : [])
        let slider = app.sliders["transport.scrubber"]
        XCTAssertTrue(slider.waitForExistence(timeout: 30), "The song has a slider")
        let total = try XCTUnwrap(seconds(slider)).total
        var missed: [String] = [], said: [String] = [], known: Set<String> = []
        for place in [0.9, 0.1, 0.9, 0.1, 0.9, 0.1] {
            slider.adjust(toNormalizedSliderPosition: place)
            // Longer than the busy time: what the slider shows then is where the song stands.
            RunLoop.current.run(until: Date().addingTimeInterval(5 * Host.pace))
            let now = seconds(slider)?.now ?? -100
            if abs(Double(now) - Double(total) * place) > Double(total) / 5 { missed.append("\(place): \(now) of \(total) s") }
            let lines = (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").filter { $0.contains("s slider ") }
            let new = lines.compactMap { $0.components(separatedBy: " | ").first }.filter { known.insert($0).inserted }
            said.append("to \(place), ends at \(now) of \(total) s:\n  " + new.joined(separator: "\n  "))
        }
        print(said.joined(separator: "\n"))
        let words = XCTAttachment(string: said.joined(separator: "\n")); words.name = "85-slider-words"; words.lifetime = .keepAlways; add(words)
        return missed
    }

    @MainActor func testTheSongHasASliderAndAVolumeUprightAndOnItsSide() throws {
        let app = launch()
        let transport = app.buttons["perform.transport"]
        XCTAssertTrue(transport.waitForExistence(timeout: 30))
        let slider = app.sliders["transport.scrubber"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10), "The song has a slider")
        let total = try XCTUnwrap(seconds(slider)).total
        XCTAssertGreaterThan(total, 2)
        slider.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? 0) >= total / 4 }, "A stopped song stays where it was put: \(String(describing: slider.value))")

        let volume = app.buttons["transport.volume"]
        XCTAssertTrue(volume.exists)
        volume.tap()
        let level = app.sliders["transport.volume.slider"]
        XCTAssertTrue(level.waitForExistence(timeout: 5), "The volume opens next to the slider")
        let before = volume.value as? String
        level.adjust(toNormalizedSliderPosition: 0.3)
        XCTAssertTrue(eventually { volume.value as? String != before && (volume.value as? String ?? "").hasPrefix("-") }, "Quieter than \(before ?? "?"): \(String(describing: volume.value))")
        app.buttons["transport.volume.reset"].tap()
        XCTAssertTrue(eventually { volume.value as? String == "+0.0 dB" }, "Reset is 0 dB, as in the Mixer: \(String(describing: volume.value))")
        shoot("84-volume")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(eventually { !level.exists })

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(eventually { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height && slider.exists && slider.isHittable && volume.isHittable },
                      "On its side the phone has them too")
        shoot("84-slider-landscape")
    }

    // MARK: Menus while the song plays

    /// The tools' menu and a channel's menu open and close again and again while the song plays. The Grid and the Mixer used to be drawn
    /// anew with every read of the engine, thirty times a second, with the open menu in them, and the app stopped answering.
    @MainActor func testMenusOpenAndCloseWhileTheSongPlays() {
        let app = launch()
        let transport = app.buttons["perform.transport"]
        XCTAssertTrue(transport.waitForExistence(timeout: 30))
        let more = app.buttons["tools.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(eventually { self.field("actualPlaying", app) == "1" }, "The song plays")
        for round in 1...5 {
            let start = Date()
            more.tap()
            let settings = app.buttons["settings.open"]
            XCTAssertTrue(settings.waitForExistence(timeout: 10), "Round \(round): the menu is there")
            XCTAssertLessThan(Date().timeIntervalSince(start), 20 * Host.pace, "Round \(round): the app answers")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            XCTAssertTrue(eventually(10) { !settings.exists }, "Round \(round): a tap beside the menu closes it")
        }
        XCTAssertEqual(field("actualPlaying", app), "1", "The song still plays")
        app.buttons["Mixer"].firstMatch.tap()
        let channel = app.buttons["mixer.track-menu.drums"]
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        for round in 1...3 {
            channel.tap()
            let rename = app.buttons["mixer.track.rename"]
            XCTAssertTrue(rename.waitForExistence(timeout: 10), "Round \(round): the channel's menu is there")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            XCTAssertTrue(eventually(10) { !rename.exists }, "Round \(round): a tap beside it closes it")
        }
        XCTAssertEqual(field("actualPlaying", app), "1")
    }

    // MARK: Claude's draft

    @MainActor func testADraftJumpsBetweenItsPartsPlaysOnAndIsAppliedWithItsLevels() throws {
        // Asked for in words, the song gets a form of its own: several parts to jump between.
        let app = launch("assistant", ["--levels"])
        let input = app.textViews["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 30))
        input.tap()
        input.typeText("compose a calm handpan ambient track")
        let ask = app.buttons["assistant.generate"]
        reveal(ask, in: app)
        ask.tap()
        XCTAssertTrue(app.navigationBars["Compose with Claude"].waitForExistence(timeout: 15), "The composer opens with the words")
        let allow = app.buttons["ai.consent.allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let compose = app.buttons["ai.compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        reveal(compose, in: app)
        compose.tap()

        let listen = app.buttons["ai.listen"]
        XCTAssertTrue(app.staticTexts["ai.explanation"].waitForExistence(timeout: 30), "The draft is there")
        reveal(listen, in: app)
        listen.tap()
        // The levels take a few seconds; the button says so and then plays.
        XCTAssertTrue(eventually(60) { listen.label.contains("Stop") }, listen.label)
        let slider = app.sliders["ai.scrubber"]
        reveal(slider, in: app)
        let total = try XCTUnwrap(seconds(slider)).total
        slider.adjust(toNormalizedSliderPosition: 0.6)
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? 0) >= total * 2 / 5 }, "The draft plays on from the slider: \(String(describing: slider.value))")
        XCTAssertTrue(listen.label.contains("Stop"), "It goes on playing")
        shoot("84-draft-slider")
        listen.tap()
        XCTAssertTrue(eventually { !listen.label.contains("Stop") })
        let place = try XCTUnwrap(seconds(slider)).now
        XCTAssertGreaterThanOrEqual(place, total * 2 / 5, "Stopped, the slider stays")
        listen.tap()
        XCTAssertTrue(eventually(60) { listen.label.contains("Stop") && (self.seconds(slider)?.now ?? 0) >= place }, "Listen goes on from there: \(String(describing: slider.value))")
        let first = app.buttons["ai.jump.0"]
        XCTAssertTrue(first.exists && app.buttons["ai.jump.1"].exists, "Every part has its chip")
        first.tap()
        XCTAssertTrue(eventually { (self.seconds(slider)?.now ?? total) < place }, "A part's chip starts the part: \(String(describing: slider.value))")

        let apply = app.buttons["ai.apply"]
        reveal(apply, in: app)
        apply.tap()
        XCTAssertTrue(eventually(60) { !app.navigationBars["Compose with Claude"].exists }, "Apply closes the composer")
        // Its levels came with it, in the same step: one Undo is enough.
        XCTAssertTrue(eventually(60) { !["none", nil].contains(self.field("masterLift", app)) }, "The song is levelled when it is applied: \(field("masterLift", app) ?? "no trace")")
        shoot("84-levelled-song")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(eventually { !app.buttons["Undo"].firstMatch.isEnabled }, "One Undo takes the song and its levels back")
    }
}
