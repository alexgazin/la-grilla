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
        app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func eventually(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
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
        XCTAssertTrue(app.buttons["song.sing"].waitForExistence(timeout: 45) && take.exists, "The song is built")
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

    @MainActor private func inView(_ element: XCUIElement, _ timeline: XCUIElement) -> Bool {
        element.exists && element.frame.midX >= timeline.frame.minX && element.frame.midX <= timeline.frame.maxX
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
        for _ in 0..<3 where !allPartsInView(app) { timeline.pinch(withScale: 0.2, velocity: -4) }
        XCTAssertTrue(eventually(5) { self.allPartsInView(app) }, "The pinch zooms out to the whole song")
    }

    // MARK: Playhead

    /// One moment of the Grid while it plays, from one snapshot of the hierarchy: the visible timeline, where
    /// bar 1 starts and how wide a bar is (from any two neighbouring bar numbers), and the transport's tick.
    /// Separate queries take seconds each on CI while the playhead moves half a bar a second, so the frames
    /// and the tick would come from different moments (build-65 CI: the follow worked, the check raced it).
    private struct PlayingGrid {
        let timeline: CGRect, barOrigin: CGFloat, barWidth: CGFloat, tick: Double
        /// The playhead on screen.
        func playheadX(bar: Double) -> CGFloat { barOrigin + CGFloat(tick / bar) * barWidth }
    }

    @MainActor private func playingGrid(_ app: XCUIApplication) -> PlayingGrid? {
        guard let root = try? app.snapshot() else { return nil }
        var pending: [any XCUIElementSnapshot] = [root]
        var timeline: CGRect?, transport: String?, bars: [Int: CGFloat] = [:]
        while let node = pending.popLast() {
            if node.identifier == "grid.timeline", node.elementType == .scrollView { timeline = node.frame }
            else if node.identifier == "perform.transport", node.elementType == .button { transport = node.value as? String }
            else if node.identifier.hasPrefix("grid.bar."), node.elementType == .staticText, let index = Int(node.identifier.dropFirst(9)) { bars[index] = node.frame.minX }
            pending.append(contentsOf: node.children)
        }
        guard let timeline, let report = transport?.components(separatedBy: "\n").first,
              let tick = field("actualTick", in: report).flatMap({ Double($0) }),
              let index = bars.keys.sorted().first(where: { bars[$0 + 1] != nil }), let start = bars[index], let next = bars[index + 1], next > start
        else { return nil }
        let width = next - start
        return PlayingGrid(timeline: timeline, barOrigin: start - CGFloat(index) * width, barWidth: width, tick: tick)
    }

    /// The bars follow the playhead while the song plays, and a scroll by hand keeps them where it put them.
    @MainActor func testTheBarsFollowThePlayheadUntilAHandScrollsThem() {
        let app = launch()
        wholeSong(app)
        let timeline = app.scrollViews["grid.timeline"]
        let first = app.staticTexts["grid.bar.0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5) && app.staticTexts["grid.bar.1"].exists)
        app.buttons["Play"].firstMatch.tap()
        // Past bar 7 (beyond the 4 bars on screen without the follow), and again four bars on.
        for target in [6.2, 10.2] {
            var seen: PlayingGrid?
            XCTAssertTrue(eventually(40) {
                seen = self.playingGrid(app)
                return (seen?.tick ?? 0) > target * self.bar
            }, "Playing on past bar \(Int(target) + 1): \(current(app))")
            guard let grid = seen else { return XCTFail("The Grid could not be observed") }
            let x = grid.playheadX(bar: bar)
            XCTAssertTrue(x >= grid.timeline.minX - 1 && x <= grid.timeline.maxX + 1,
                          "The playhead at bar \(String(format: "%.2f", grid.tick / bar + 1)) is in view: x \(x) in \(grid.timeline)")
            // Without the follow the playhead would be past the right edge; the bars have moved on from bar 1.
            XCTAssertLessThan(grid.barOrigin + grid.barWidth / 2, grid.timeline.minX, "The bars moved on from bar 1: \(grid)")
        }
        shoot("65-follow")

        // A hand drags the bars back to the start: the follow leaves them there while the song plays on.
        for _ in 0..<5 where !inView(first, timeline) {
            let start = timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: timeline.frame.width * 0.15, dy: 14))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: timeline.frame.width * 0.7, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
        XCTAssertTrue(inView(first, timeline), "Bar 1 is in view")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertTrue(playing(app))
        XCTAssertTrue(inView(first, timeline), "The bars stayed where the hand put them")
        stop(app)
    }
}
