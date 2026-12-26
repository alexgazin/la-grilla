import XCTest

/// 65 · Andrey's build-64 notes on the Grid, on the 48-bar Whole song (six parts of 8 bars, canned with
/// `--claude-stub`): a selected part no longer holds playback in a loop, the loop chip on the transport
/// lets a loop go with one tap while the song plays on, "Show the whole song" puts every part in view,
/// and the bars follow the playhead until a hand scrolls them.
final class Build65GridUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    private let bar = 3840.0

    @MainActor private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--claude-stub", "--project-store-id", UUID().uuidString,
                               "--screen", "grid", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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

    /// The first line of the runtime trace (`CURRENT | ready=… loopEnabled=… actualTick=…`).
    @MainActor private func current(_ app: XCUIApplication) -> String {
        (app.buttons["perform.transport"].value as? String ?? "").components(separatedBy: "\n").first ?? ""
    }
    private func field(_ key: String, in report: String) -> String? {
        report.split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }
    @MainActor private func tick(_ app: XCUIApplication) -> Double { Double(field("actualTick", in: current(app)) ?? "") ?? -1 }
    @MainActor private func playing(_ app: XCUIApplication) -> Bool { field("actualPlaying", in: current(app)) == "1" }

    /// The song length in the arrangement header ("48 bars").
    @MainActor private func songBars(_ app: XCUIApplication) -> String {
        let header = app.staticTexts["grid.zoom-diagnostics"]
        return header.exists ? header.label : ""
    }

    /// The section chip that is selected (the part a loop starts at).
    @MainActor private func selectedPart(_ app: XCUIApplication) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.section.'")).allElementsBoundByIndex.first { $0.isSelected }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Projects › Whole song › Build › Take: the 48-bar song open on the Grid.
    @MainActor private func wholeSong(_ app: XCUIApplication) {
        app.buttons["Projects"].tap()
        let card = app.buttons["project.whole-song"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Projects offers a whole song")
        card.tap()
        XCTAssertTrue(app.navigationBars["Whole song"].waitForExistence(timeout: 10))
        let build = app.buttons["song.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5) && build.isEnabled)
        build.tap()
        let take = app.buttons["song.take"]
        // 84: 77 seconds on one Intel machine, more than 145 on another; every step of the song was equally slow there.
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: Host.pace > 1 ? 300 : 45) && take.exists, "The song is built")
        take.tap()
        XCTAssertTrue(eventually(20) { self.songBars(app) == "48 bars" }, "The 48-bar song is open: \(songBars(app))")
    }

    @MainActor private func stop(_ app: XCUIApplication) {
        let stop = app.buttons["Stop"].firstMatch
        if stop.exists { stop.tap() }
        XCTAssertTrue(eventually { !self.playing(app) })
    }

    /// Every part's block lies inside the visible timeline.
    @MainActor private func allPartsInView(_ app: XCUIApplication, count: Int = 6) -> Bool {
        let timeline = app.scrollViews["grid.timeline"].frame
        return (0..<count).allSatisfy { index in
            let block = any(app, "grid.form.\(index)")
            return block.exists && block.frame.minX >= timeline.minX - 1 && block.frame.maxX <= timeline.maxX + 1
        }
    }

    /// 84 · Scrolls the Grid's page up by the track headers until the bars end above the tools. They run on under them, and XCTest starts
    /// the fingers of a pinch in the corners of the element's frame: the lower one would come down on Claude. False: they still run on.
    @MainActor private func liftBarsAboveTools(_ app: XCUIApplication) -> Bool {
        let timeline = app.scrollViews["grid.timeline"], tools = app.buttons["backing.open"]
        var lifted = false
        for _ in 0..<4 {
            let frame = timeline.frame, top = tools.frame.minY
            lifted = frame.maxY <= top
            if lifted { break }
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 12, dy: (frame.minY + top) / 2))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: top - frame.maxY - 40)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return lifted
    }

    // MARK: Loop

    /// Andrey: on a 44-bar arrangement only the selected Intro (1–4) looped. A song with parts plays through;
    /// a loop shows on the transport, and its chip (or a tap on the selected part) lets the song play on.
    @MainActor func testTheSongPlaysThroughAndTheLoopChipLetsItPlayOn() {
        let app = launch()
        wholeSong(app)
        let chip = app.buttons["transport.loop-chip"]
        XCTAssertFalse(chip.exists, "Nothing holds playback, so no chip")
        XCTAssertEqual(field("loopEnabled", in: current(app)), "false", current(app))
        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(eventually(30) { self.tick(app) > 4.5 * self.bar }, "Playback runs past bar 4: \(current(app))")
        stop(app)
        shoot("65-plays-through")

        // The loop button loops the selected part, and the chip says which bars.
        app.buttons["Return to start"].firstMatch.tap()
        app.buttons["transport.loop"].firstMatch.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "A loop on part of the song shows on the transport")
        XCTAssertTrue(chip.label.hasPrefix("Loop: ") && chip.label.hasSuffix("bars 1–8"), chip.label)
        XCTAssertEqual(field("loopRangeCount", in: current(app)), String(8 * 3840), current(app))
        XCTAssertTrue(chip.isHittable)
        shoot("65-loop-chip")

        // One tap on the chip while it plays: the loop is off and the song goes on past the part.
        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(eventually { self.playing(app) })
        chip.tap()
        XCTAssertTrue(eventually(5) { !chip.exists }, "The chip leaves with the loop")
        XCTAssertEqual(field("loopEnabled", in: current(app)), "false", current(app))
        XCTAssertTrue(playing(app), "The transport kept playing")
        XCTAssertTrue(eventually(40) { self.tick(app) > 8.5 * self.bar }, "The song played on past the part: \(current(app))")
        stop(app)

        // Deselecting: a tap on the part that holds the loop lets it go too.
        app.buttons["transport.loop"].firstMatch.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        guard let part = selectedPart(app) else { return XCTFail("A part is selected") }
        XCTAssertEqual(part.value as? String, "Looping")
        part.tap()
        XCTAssertTrue(eventually(5) { !chip.exists }, "A tap on the looping part lets the song play on")
        XCTAssertEqual(field("loopEnabled", in: current(app)), "false", current(app))
    }

    // MARK: Overview

    /// "Show the whole song" puts all six parts in the width, in portrait and landscape; a part on the map
    /// opens it; the pinch zooms out as far.
    @MainActor func testTheWholeSongFitsAndAPartOnTheMapOpensIt() {
        let app = launch()
        wholeSong(app)
        let timeline = app.scrollViews["grid.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        XCTAssertFalse(allPartsInView(app), "At the usual zoom a 48-bar song is wider than the screen")
        let whole = app.buttons["grid.whole-song"]
        XCTAssertTrue(whole.waitForExistence(timeout: 5))
        XCTAssertEqual(whole.label, "Show the whole song")
        whole.tap()
        XCTAssertTrue(eventually(5) { self.allPartsInView(app) }, "Every part is in view")
        XCTAssertEqual(whole.value as? String, "On")
        XCTAssertEqual(songBars(app), "48 bars")
        shoot("65-whole-song-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(eventually(8) { self.allPartsInView(app) }, "Still the whole song in landscape")
        shoot("65-whole-song-landscape")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(eventually(8) { self.allPartsInView(app) }, "And back in portrait")

        // A tap on the Bridge on the map opens it, at the bars' width from before.
        let bridge = any(app, "grid.form.4")
        let mapWidth = bridge.frame.width
        bridge.tap()
        XCTAssertTrue(eventually(5) {
            bridge.frame.width > mapWidth * 2 && bridge.frame.minX >= timeline.frame.minX - 1 && bridge.frame.minX < timeline.frame.maxX - 20
        }, "The Bridge opens in view: \(bridge.frame) in \(timeline.frame), \(mapWidth) on the map")
        XCTAssertFalse(allPartsInView(app))
        XCTAssertTrue(selectedPart(app)?.label.contains("Bridge") == true, selectedPart(app)?.label ?? "No part selected")
        XCTAssertEqual(whole.value as? String, "Off")

        // Pinching out stops with the whole song in view.
        XCTAssertTrue(liftBarsAboveTools(app), "Both fingers of the pinch land on the bars")
        for _ in 0..<3 { if allPartsInView(app) { break }; timeline.pinch(withScale: 0.2, velocity: -4) }
        // Second 65 run: a quick pinch also read as the two-finger undo tap, and the song was gone.
        XCTAssertEqual(songBars(app), "48 bars", "A pinch never undoes the song")
        XCTAssertTrue(eventually(5) { self.allPartsInView(app) }, "The pinch zooms out to the whole song")
    }

    // MARK: Playhead

    /// One moment of the Grid while it plays, from one snapshot of the hierarchy: the visible timeline, where
    /// bar 1 starts and how wide a bar is (from any two neighbouring bar numbers), and where the transport's
    /// counter stands. Separate queries take seconds each on CI while the playhead moves half a bar a second,
    /// so the frames and the position would come from different moments (build-65 CI: the follow worked, the
    /// check raced it). The position is the counter in the transport's label ("07 : 2, PLAYING"): a snapshot
    /// cuts accessibility values at 512 characters, before the runtime trace's actualTick (second 65 run).
    private struct PlayingGrid {
        let timeline: CGRect, barOrigin: CGFloat, barWidth: CGFloat
        /// The counter in bars from the start ("07 : 2" is 6.25): the playhead lies in this beat.
        let position: Double
        let playing: Bool
        /// The tools under the bars, and Catch playhead while it shows.
        let tools: [CGRect], catchButton: CGRect?
        func x(atBars bars: Double) -> CGFloat { barOrigin + CGFloat(bars) * barWidth }
        var counter: String { String(format: "%02d : %d", Int(position) + 1, Int((position - position.rounded(.down)) * 4) + 1) }
    }

    @MainActor private func playingGrid(_ app: XCUIApplication) -> PlayingGrid? {
        guard let root = try? app.snapshot() else { return nil }
        var pending: [any XCUIElementSnapshot] = [root]
        var timeline: CGRect?, transport: String?, bars: [Int: CGFloat] = [:], tools: [CGRect] = [], catchButton: CGRect?
        while let node = pending.popLast() {
            if node.identifier == "grid.timeline", node.elementType == .scrollView { timeline = node.frame }
            else if node.identifier == "perform.transport", node.elementType == .button { transport = node.label }
            else if node.identifier.hasPrefix("grid.bar."), node.elementType == .button, let index = Int(node.identifier.dropFirst(9)) { bars[index] = node.frame.minX }
            else if ["backing.open", "harmony.open", "notes.open", "assistant.open", "tools.more"].contains(node.identifier), node.elementType == .button { tools.append(node.frame) }
            else if node.identifier == "grid.catch-playhead", node.elementType == .button { catchButton = node.frame }
            pending.append(contentsOf: node.children)
        }
        let counter = (transport?.split(separator: ",").first ?? "").split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let timeline, counter.count == 2, let playingBar = counter[0], let beat = counter[1], playingBar > 0, (1...4).contains(beat),
              let index = bars.keys.sorted().first(where: { bars[$0 + 1] != nil }), let start = bars[index], let next = bars[index + 1], next > start
        else { return nil }
        let width = next - start
        return PlayingGrid(timeline: timeline, barOrigin: start - CGFloat(index) * width, barWidth: width,
                           position: Double(playingBar - 1) + Double(beat - 1) / 4, playing: transport?.contains("PLAYING") == true,
                           tools: tools, catchButton: catchButton)
    }

    /// Waits until the song has played past `target` bars; the bars have come along with the playhead. Nil: they have not (the test has failed).
    @MainActor private func followed(_ app: XCUIApplication, past target: Double) -> PlayingGrid? {
        var seen: PlayingGrid?
        let reached = eventually(40) {
            seen = self.playingGrid(app)
            return (seen?.position ?? 0) > target
        }
        XCTAssertTrue(reached, "Playing on past bar \(Int(target) + 1): \(seen.map { "counter \($0.counter)" } ?? "the Grid could not be observed"), \(current(app))")
        guard reached, let grid = seen else { return nil }
        // The whole beat the counter shows lies in view (the line is somewhere in it).
        let from = grid.x(atBars: grid.position), to = grid.x(atBars: grid.position + 0.25)
        XCTAssertTrue(from >= grid.timeline.minX - 1 && to <= grid.timeline.maxX + 1,
                      "The playhead at \(grid.counter) is in view: \(from)…\(to) in \(grid.timeline)")
        // Without the follow the playhead would be past the right edge; the bars have moved on from bar 1.
        XCTAssertLessThan(grid.barOrigin + grid.barWidth / 2, grid.timeline.minX, "The bars moved on from bar 1: \(grid)")
        return grid
    }

    /// The bars follow the playhead while the song plays, and a scroll by hand keeps them where it put them.
    @MainActor func testTheBarsFollowThePlayheadUntilAHandScrollsThem() {
        let app = launch()
        wholeSong(app)
        XCTAssertTrue(app.buttons["grid.bar.0"].waitForExistence(timeout: 5) && app.buttons["grid.bar.1"].exists)
        app.buttons["Play"].firstMatch.tap()
        // Past bar 7 (beyond the 4 bars on screen without the follow), and again four bars on.
        for target in [6.2, 10.2] { if followed(app, past: target) == nil { return } }
        shoot("65-follow")

        // Once more from the start, so that the whole song is left for the hand. 84: on the Intel machines the looks above took more than a
        // third of its 96 s, and it had stopped before the hand came.
        app.buttons["Return to start"].firstMatch.tap()
        XCTAssertTrue(eventually { self.playingGrid(app).map { !$0.playing && $0.position < 1 } ?? false }, "The song is back at its start: \(current(app))")
        app.buttons["Play"].firstMatch.tap()
        guard let bars = followed(app, past: 6.2)?.timeline else { return }

        // A hand flicks the bars back: the follow leaves them where they come to rest while the song plays on. 84: one flick from a place the
        // last look gave. How far back it brings them depends on how long the machine took, so no bar is named: from one look to another, a bar
        // of music later, the bars have not moved a point.
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: bars.minX + bars.width * 0.15, dy: bars.minY + 14))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: bars.width * 0.7, dy: 0)),
                    withVelocity: XCUIGestureVelocity(rawValue: 3000), thenHoldForDuration: 0)
        var put: PlayingGrid?, look: PlayingGrid?
        let stayed = eventually(20) {
            look = self.playingGrid(app)
            guard let now = look else { return false }
            // They still glide from the flick, or follow: the next look compares with this one.
            guard let rest = put, abs(now.barOrigin - rest.barOrigin) <= 1 else { put = now; return false }
            return now.position >= rest.position + 1
        }
        guard stayed, let later = look else {
            return XCTFail("The bars stay where the hand put them while the song plays on: \(String(describing: put)), then \(String(describing: look))")
        }
        XCTAssertTrue(later.playing, "The song plays on: \(later)")
        XCTAssertGreaterThan(later.x(atBars: later.position), later.timeline.maxX, "The playhead is out of view: \(later)")
        // 84: Catch playhead shows by now, over the bars. It lay on the tools, and Claude and More could not be pressed.
        guard let button = later.catchButton else { return XCTFail("Catch playhead shows while the playhead is out of view: \(later)") }
        XCTAssertEqual(later.tools.count, 5, "Every tool is under the bars: \(later)")
        XCTAssertFalse(later.tools.contains { $0.intersects(button) }, "Catch playhead leaves the tools free: \(later)")
        shoot("65-catch-playhead")
        stop(app)
    }
}

/// 65 · A, on the Claude screen: a swipe up that started on the Claude | Commands picker never scrolled the page
/// (the segments' slide held every drag; the recording showed only the pressed segment). Up or down is the scroll
/// view's now; sideways still slides the puck, and a tap still chooses.
final class Build65SegmentsUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 360 }

    @MainActor func testASwipeUpOnAPickerScrollsTheSheetAndASlideStillChooses() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--runtime-trace", "--device-output-startup", "--project-store-id", UUID().uuidString,
                               "--appearance", "dark", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))

        // An empty song and the local sketch, so the review runs on well below the mode picker.
        app.buttons["Projects"].tap()
        XCTAssertTrue(app.buttons["project.new"].waitForExistence(timeout: 5)); app.buttons["project.new"].tap()
        XCTAssertTrue(app.buttons["project.template.empty"].waitForExistence(timeout: 5)); app.buttons["project.create"].tap()
        XCTAssertTrue(app.staticTexts["grid.empty-state"].waitForExistence(timeout: 5))
        app.buttons["assistant.open"].tap()
        XCTAssertTrue(app.buttons["assistant.examples"].waitForExistence(timeout: 5)); app.buttons["assistant.examples"].tap()
        let example = app.buttons["assistant.example.sketch"]
        XCTAssertTrue(example.waitForExistence(timeout: 5)); example.tap()
        let scroll = app.scrollViews["assistant.review-scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        let generate = app.buttons["assistant.generate"]
        XCTAssertTrue(app.reach(generate, in: app.sheetBand(), x: 6, attempts: 22), "Generate in reach"); generate.tap()
        XCTAssertTrue(app.staticTexts["assistant.sketch.parts"].waitForExistence(timeout: 8))

        let commands = scroll.buttons.matching(NSPredicate(format: "label == %@", "Commands")).firstMatch
        XCTAssertTrue(commands.waitForExistence(timeout: 5), "Claude's mode picker")
        func claude() throws -> XCUIElement {
            let row = commands.frame.midY
            let segments = scroll.buttons.matching(NSPredicate(format: "label == %@", "Claude")).allElementsBoundByIndex
            return try XCTUnwrap(segments.first { abs($0.frame.midY - row) < 6 }, "The Claude segment beside Commands")
        }

        // The picker low in the clear band (the drags run in the margin), with the review under it still to come.
        // Never back up to the top: a pull down there would take the sheet away.
        let band = app.sheetBand()
        let low = (band.lowerBound + (band.upperBound - band.lowerBound) / 2)...band.upperBound
        if !app.reach(commands, in: low, x: 6, attempts: 22) { XCTAssertTrue(app.reach(commands, in: band, x: 6, attempts: 22), "The mode picker in reach") }
        XCTAssertTrue(try claude().isSelected); XCTAssertFalse(commands.isSelected)

        // A swipe up that starts on the Commands segment: the page moves with it, and nothing is chosen.
        let before = commands.frame.midY
        let distance = min(260, before - band.lowerBound - 40)
        XCTAssertGreaterThan(distance, 120, "Room for the swipe above the picker at \(before) in \(band)")
        let start = commands.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)), withVelocity: .fast, thenHoldForDuration: 0.3)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let after = commands.frame.midY
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "65-segments-swipe-up"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertGreaterThan(before - after, 40, "A swipe up of \(Int(distance)) pt from the picker scrolls the page (picker \(before) → \(after))")
        XCTAssertTrue(try claude().isSelected, "A swipe up chooses nothing"); XCTAssertFalse(commands.isSelected)

        // Sideways from Claude to Commands: the slide still chooses (its release does not tap Claude back).
        XCTAssertTrue(app.isClear(commands, in: band), "The picker still in the clear band after the swipe")
        let from = try claude().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: commands.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(selected(commands, true), "A slide along the picker chooses Commands")
        XCTAssertFalse(try claude().isSelected)

        // And a tap still chooses (after the 0.35 s in which a slide's release is no tap). Commands has no review
        // under the picker, so the page may have closed up around it.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(app.reach(commands, in: app.sheetBand(), x: 6, attempts: 12), "The mode picker in reach in Commands")
        try claude().tap()
        XCTAssertTrue(selected(commands, false), "A tap on Claude chooses it again")
        XCTAssertTrue(try claude().isSelected)
    }

    @MainActor private func selected(_ element: XCUIElement, _ value: Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * Host.pace)
        repeat {
            if element.exists, element.isSelected == value { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return element.exists && element.isSelected == value
    }
}
