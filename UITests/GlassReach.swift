import XCTest

/// 58-LG · Liquid Glass lets content run on under the floating layer: the studio's header and
/// console float over Grid, Jam and Mixer, and a sheet's rows scroll on to the bottom edge of the
/// screen. XCTest calls an element hittable as soon as its centre is inside the window and does
/// not scroll it any further, so a tap can land on a floating bar (a Jam control under the console
/// taps the console) or in the home-indicator strip, where it never reaches the row. `reach`
/// drags the content slowly, with no fling, until the element sits in the clear band.
extension XCUIApplication {
    /// The strip along the bottom edge of the screen (the home indicator) that a tap stays out of.
    /// Floating bars sit just above it, so their buttons count as clear.
    static let homeIndicatorStrip: CGFloat = 34

    /// Portrait studio: the band between the floating header and the floating console.
    @MainActor func studioBand() -> ClosedRange<CGFloat> {
        let window = windows.firstMatch.frame
        var top = window.minY + 60, bottom = window.maxY - XCUIApplication.homeIndicatorStrip
        // The tempo and key line is the header's lowest row.
        let tempo = buttons["studio.tempo"].firstMatch
        if tempo.exists, tempo.frame.maxY < window.midY { top = max(top, tempo.frame.maxY + 6) }
        // The console: the quick bar (when something is pinned), the loop chip (65: while a loop holds part of the
        // song; alone at the bottom in landscape), then the transport and the tabs.
        for bar in [otherElements["quickbar"].firstMatch, buttons["transport.loop-chip"].firstMatch, buttons["perform.transport"].firstMatch] where bar.exists {
            let frame = bar.frame
            if frame.minY > window.midY { bottom = min(bottom, frame.minY - 12) }
        }
        return top...max(top + 1, bottom)
    }

    /// An open sheet: below the front sheet's navigation bar, above the home-indicator strip (and
    /// above the keyboard while one is up).
    @MainActor func sheetBand() -> ClosedRange<CGFloat> {
        let window = windows.firstMatch.frame
        var top = window.minY + 100
        // Stacked sheets: the front one's bar is the lowest.
        for bar in navigationBars.allElementsBoundByIndex where bar.exists {
            // 84: a sheet that closes takes its bar away between the question and the answer; `frame` then fails the test.
            guard let frame = try? bar.snapshot().frame else { continue }
            if frame.height > 0, frame.maxY < window.maxY - 120 { top = max(top, frame.maxY + 4) }
        }
        var bottom = window.maxY - XCUIApplication.homeIndicatorStrip
        // While a field is being edited the keyboard covers the lower rows: a row under it is
        // not tappable, and XCTest cannot even tell its hittability (no valid activation point).
        let keyboard = keyboards.firstMatch
        if keyboard.exists {
            let frame = keyboard.frame
            if frame.height > 0, frame.minY > window.midY { bottom = min(bottom, frame.minY - 4) }
        }
        return top...max(top + 1, bottom)
    }

    /// 84 · Before the first ⌘ key of a launch. XCTest plugs its keyboard in for each key and pulls it out again, and an
    /// app launched without a keyboard registers its shortcuts with iPadOS about half a second after the first key. Before
    /// that its ⌘ keys are not matched: of ⌘1 only the digit reaches the app, and the home screen takes ⌃⌘S (system logs of
    /// builds 82 and 83; only the run's first launch still has a keyboard). Return (Back to start, which changes nothing
    /// here) plugs it in, and ⌘2 is pressed until Jam opens. The keys under test come after this, each pressed once.
    @MainActor func wakeShortcuts(file: StaticString = #filePath, line: UInt = #line) {
        let jam = buttons["Jam"].firstMatch
        for _ in 0..<4 {
            typeKey(.return, modifierFlags: [])
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            typeKey("2", modifierFlags: .command)
            let deadline = Date().addingTimeInterval(4 * Host.pace)
            repeat {
                if jam.isSelected { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            } while Date() < deadline
        }
        XCTFail("⌘2 opens Jam: \(commandLog)", file: file, line: line)
    }

    /// 84 · What the menu bar did with the last keys (`TabletTestReadouts`), for the messages of the key tests: the panels'
    /// requests, the workspace, what makes the menus rest, then the last commands with their time in milliseconds
    /// ("-" in front: held back as a repeat of the same press).
    @MainActor var commandLog: String {
        let log = staticTexts["ipad.commands.log"].firstMatch
        return log.exists ? log.label : "no readout"
    }

    /// 84 · Presses a key once and waits until the counts have stood still for two seconds. `ran`: the commands the press
    /// carried out; `held`: its repeats that were held back.
    @MainActor func pressOnce(_ key: String, _ flags: XCUIElement.KeyModifierFlags) -> (ran: Int, held: Int) {
        let ran = staticTexts["ipad.commands"].firstMatch, held = staticTexts["ipad.commands.held"].firstMatch
        XCTAssertTrue(ran.waitForExistence(timeout: 10), "the shell counts its commands")
        let before = (Int(ran.label) ?? -1, Int(held.label) ?? -1)
        typeKey(key, modifierFlags: flags)
        var now = before, changed = Date()
        let deadline = Date().addingTimeInterval(15 * Host.pace)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let next = (Int(ran.label) ?? -1, Int(held.label) ?? -1)
            if next != now { now = next; changed = Date() }
        } while Date().timeIntervalSince(changed) < 2 && Date() < deadline
        return (now.0 - before.0, now.1 - before.1)
    }

    /// 84 · Presses a system switch on its knob, at the trailing edge of its row: a tap on the middle of the row does not flip it.
    @MainActor func flip(_ toggle: XCUIElement, in band: ClosedRange<CGFloat>) {
        reach(toggle, in: band)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    /// Whether `element` can be tapped inside `band` (its centre, and up to 22 pt around it).
    @MainActor func isClear(_ element: XCUIElement, in band: ClosedRange<CGFloat>) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty else { return false }
        let half = min(frame.height / 2, 22)
        return frame.midY - half >= band.lowerBound && frame.midY + half <= band.upperBound && element.isHittable
    }

    /// 84 · Whether `element` stands on a navigation bar. Its name is looked up, not its place: rows run on under the bar's glass.
    @MainActor private func standsOnABar(_ element: XCUIElement) -> Bool {
        let name = element.identifier
        return !name.isEmpty && navigationBars.descendants(matching: .any).matching(identifier: name).firstMatch.exists
    }

    /// Drags the content under `band` slowly (a hold at the end, so nothing flings) until
    /// `element` is clear in it. A missing element is looked for further down. `x` is where the
    /// drag runs: a side margin, away from pads and cards that answer a press.
    @MainActor @discardableResult
    func reach(_ element: XCUIElement, in band: ClosedRange<CGFloat>, x: CGFloat = 12, attempts: Int = 12) -> Bool {
        var dragged: CGFloat?
        for _ in 0..<attempts {
            if isClear(element, in: band) { return true }
            let height = band.upperBound - band.lowerBound
            guard height > 80 else { return false }
            let middle = (band.lowerBound + band.upperBound) / 2
            // How far the content moves: the element's centre to the middle of the band (positive:
            // it is below, so the content moves up). A missing element lies further down.
            var distance = height * 0.6
            var current: CGFloat?
            if element.exists {
                let frame = element.frame
                if !frame.isEmpty { current = frame.midY; distance = frame.midY - middle }
            }
            // 84: a control on a navigation bar never scrolls, and a pull on content that is at its top pulls the sheet itself down.
            if dragged == nil, let current, current < band.lowerBound, standsOnABar(element) { return element.isHittable }
            // A control on a bar that does not scroll (a toolbar, a floating action) stays put after a
            // drag: moving the content will not move it, so leave it where it is.
            if let current, let dragged, abs(current - dragged) < 2 { return false }
            let limit = height * 0.8
            distance = max(-limit, min(limit, distance))
            guard abs(distance) >= 4 else {
                // In the band but not hittable yet (an animation): give it a moment.
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                continue
            }
            dragged = current
            let origin = coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: x, dy: middle + distance / 2))
            let end = origin.withOffset(CGVector(dx: x, dy: middle - distance / 2))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return isClear(element, in: band)
    }
}

// 84 · Bars that float inside a screen, above its own lower edge. Content runs on under them too: a stem's label under the Grid's chips
// opened Backing, a track's Sound button under the transport started the song.
extension XCUIApplication {
    /// `studioBand()` above everything that floats there: the Grid's row of chips (Backing … More) and the song's slider over the transport.
    @MainActor func clearStudioBand() -> ClosedRange<CGFloat> {
        let band = studioBand(), middle = windows.firstMatch.frame.midY
        var bottom = band.upperBound
        for bar in [buttons["backing.open"].firstMatch, sliders["transport.scrubber"].firstMatch] where bar.exists {
            let frame = bar.frame
            if !frame.isEmpty, frame.minY > middle { bottom = min(bottom, frame.minY - 12) }
        }
        return band.lowerBound...max(band.lowerBound + 1, bottom)
    }

    /// `sheetBand()` above `bar`, the button that floats at the lower edge of an open sheet. A bar that is not there changes nothing.
    @MainActor func sheetBand(above bar: XCUIElement) -> ClosedRange<CGFloat> {
        let band = sheetBand()
        guard bar.exists else { return band }
        let frame = bar.frame
        guard !frame.isEmpty, frame.minY > band.lowerBound + 120 else { return band }
        return band.lowerBound...min(band.upperBound, frame.minY - 4)
    }

    /// Brings a row of an open sheet clear above `bar`. Measured twice: a sheet at half height grows with the first drag.
    @MainActor @discardableResult func reach(_ element: XCUIElement, above bar: XCUIElement) -> Bool {
        reach(element, in: sheetBand(above: bar))
        return reach(element, in: sheetBand(above: bar))
    }
}

extension XCUIElement {
    /// 84 · A percent slider moved the way a careful finger does it: from its thumb, slowly, and at rest before the finger
    /// lifts. A drag let go at speed runs on past the finger on iOS 26.
    @MainActor func slide(to place: Double) {
        let now = Double((value as? String ?? "").filter(\.isNumber)).map { $0 / 100 } ?? 0.5
        // The thumb's centre stays a little inside both ends of the slider.
        func spot(_ share: Double) -> XCUICoordinate { coordinate(withNormalizedOffset: CGVector(dx: 0.5 + (share - 0.5) * 0.94, dy: 0.5)) }
        spot(now).press(forDuration: 0.1, thenDragTo: spot(place), withVelocity: .slow, thenHoldForDuration: 0.4)
    }
}
