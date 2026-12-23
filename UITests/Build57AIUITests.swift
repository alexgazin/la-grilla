import XCTest

/// Build 57 · The AI layer: generators (melody writer, part variants, continue the idea), the
/// word tools (bar edits, lyrics → form, rhymes, explain, doctor, mix in words, words for
/// sharing), learning (rhythm trainer, harmony teacher) and the band sheet. Every answer is
/// canned (`--ai-fixture`), never the network; `--ai-fixture-fail=offline` makes Claude fail.
/// Chords from a photo is not covered: "Read with Claude" needs a photo from the system picker,
/// and there is no launch argument that hands the app one.
final class Build57AIUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false; executionTimeAllowance = 300 }

    @MainActor private func launch(_ screen: String? = "grid", _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--device-output-startup", "--ai-fixture", "--project-store-id", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (screen.map { ["--screen", $0] } ?? []) + extra
        app.keepLogQuiet(); app.launch()
        XCTAssertTrue(app.buttons["perform.transport"].waitForExistence(timeout: 30))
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

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 { if element.exists && element.isHittable { break }; app.swipeUp() }
    }

    /// Scrolls the sheet whose page holds `anchor` until `element` can be tapped: up for rows
    /// below (a half-height sheet grows first), down for rows scrolled off the top.
    @MainActor private func sheetReveal(_ element: XCUIElement, anchor: String, in app: XCUIApplication) {
        let page = app.scrollViews.containing(.any, identifier: anchor).firstMatch
        for _ in 0..<12 {
            if element.exists && element.isHittable { break }
            guard page.exists else { app.swipeUp(); continue }
            let above = element.exists && element.frame.maxY < page.frame.minY + 20
            if above { page.swipeDown() } else { page.swipeUp() }
        }
        // 58-LG: a half-height sheet floats on glass and its rows run on to its bottom edge, where
        // XCTest still calls Apply or a variant chip hittable but the tap (y ≈ 940) is lost.
        app.reach(element, in: app.sheetBand())
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func text(_ element: XCUIElement) -> String {
        guard element.exists else { return "" }
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    /// Opens an item of the Grid's "More studio tools" menu, inside a submenu when given
    /// (found by its identifier, or by its title where the menu doesn't carry one).
    @MainActor private func tool(_ app: XCUIApplication, _ identifier: String, in submenu: String? = nil, title: String? = nil) {
        let more = app.buttons["tools.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        if let submenu {
            var group = app.buttons[submenu]
            if !group.waitForExistence(timeout: 3), let title { group = app.buttons[title].firstMatch }
            XCTAssertTrue(group.waitForExistence(timeout: 5), "\(submenu) is a submenu of More studio tools")
            group.tap()
        }
        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(identifier) is in the tools menu")
        item.tap()
    }

    /// Taps a bar number on the ruler, then one of the selection's actions (the row scrolls sideways).
    @MainActor private func selectBar(_ bar: Int, then identifier: String, in app: XCUIApplication) {
        let number = app.buttons["grid.bar.\(bar)"]
        XCTAssertTrue(number.waitForExistence(timeout: 10), "Bar numbers sit on the ruler")
        number.tap()
        let label = any(app, "grid.selection"), clear = app.buttons["grid.selection.clear"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "Tapping a bar number selects the bar")
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(identifier) is offered for the selection")
        for _ in 0..<6 {
            guard !button.isHittable && clear.exists else { break }
            let y = clear.frame.midY, origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: clear.frame.minX - 16, dy: y))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: label.frame.maxX + 16, dy: y)))
        }
        button.tap()
    }

    @MainActor private func undo(_ app: XCUIApplication) {
        let button = app.buttons["Undo"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { button.isEnabled }, "Something to undo")
        button.tap()
    }

    @MainActor private func canUndo(_ app: XCUIApplication) -> Bool { app.buttons["Undo"].firstMatch.isEnabled }

    @MainActor private func sectionCount(_ app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.section.'")).count
    }

    /// Turns a SwiftUI toggle on: the row is one element, the switch inside it is what flips.
    @MainActor private func switchOn(_ toggle: XCUIElement) {
        guard (toggle.value as? String) != "1" else { return }
        // The knob sits at the trailing edge; a tap on the row's label does not flip it.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if !eventually(3, { (toggle.value as? String) == "1" }) {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        }
        XCTAssertTrue(eventually { (toggle.value as? String) == "1" }, "\(toggle.identifier) is on")
    }

    /// Opens the Lyrics sheet from the piano roll's tools (the `notes` screen has a melody).
    @MainActor private func openLyrics(_ app: XCUIApplication) {
        let tools = app.buttons["notes.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 10), "The piano roll is open")
        tools.tap()
        let lyrics = app.buttons["Lyrics…"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5), "Lyrics are in the note tools")
        lyrics.tap()
        XCTAssertTrue(app.textViews["lyrics.text"].waitForExistence(timeout: 10), "The Lyrics sheet opens")
    }

    @MainActor private func enter(_ words: String, into editor: XCUIElement) {
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: editor)
        XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 5), .completed, "The editor takes the keyboard")
        editor.typeText(words)
    }

    // MARK: Generators

    @MainActor func testMelodyFromTheGridSelectionKeepsAsOneUndo() {
        let app = launch()
        XCTAssertFalse(canUndo(app), "A fresh song has nothing to undo")
        XCTAssertFalse(app.buttons["grid.mute.3"].exists, "The demo has chords, drums and bass")
        selectBar(0, then: "grid.selection.melody", in: app)
        XCTAssertTrue(any(app, "melody.scope").waitForExistence(timeout: 10), "The melody writer opens")
        XCTAssertTrue(eventually { app.buttons["melody.target.1"].isSelected }, "It opens on the selected bars")
        let apply = app.buttons["ai.apply"], cost = any(app, "ai.cost")
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "Three variants are made on this iPhone at once")
        XCTAssertTrue(cost.label.contains("On this iPhone"), cost.label)
        for index in 0..<3 { XCTAssertTrue(app.buttons["ai.variant.\(index)"].exists, "Variant \(index) is offered") }

        let claude = app.buttons["melody.claude"]
        sheetReveal(claude, anchor: "melody.scope", in: app)
        claude.tap()
        XCTAssertTrue(eventually { self.text(self.any(app, "ai.explanation")).contains("Fixture") }, "Claude's ideas replace them")
        XCTAssertEqual(cost.label, "Test answer")
        let second = app.buttons["ai.variant.1"]
        sheetReveal(second, anchor: "melody.scope", in: app)
        second.tap()
        XCTAssertTrue(eventually { second.isSelected })
        shoot("57ai-melody-preview")
        sheetReveal(apply, anchor: "melody.scope", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.buttons["melody.close"].exists }, "Keep closes the writer")
        XCTAssertTrue(eventually { app.buttons["grid.mute.3"].exists }, "The melody is a new track")
        undo(app)
        XCTAssertTrue(eventually { !self.canUndo(app) }, "One Undo takes the whole melody back")
        XCTAssertTrue(eventually { !app.buttons["grid.mute.3"].exists }, "The new track is gone")
    }

    @MainActor func testPartVariantsOfferABCAndKeepIsOneUndo() {
        let app = launch()
        XCTAssertFalse(canUndo(app))
        tool(app, "tools.variants", in: "tools.create", title: "Create")
        XCTAssertTrue(any(app, "variants.part").waitForExistence(timeout: 10), "New variants open on the selected part")
        XCTAssertTrue(app.buttons["variants.role.0"].isSelected, "The chords lane is first")
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        let claude = app.buttons["variants.claude"]
        sheetReveal(claude, anchor: "variants.part", in: app)
        claude.tap()
        XCTAssertTrue(eventually { self.text(self.any(app, "ai.explanation")).contains("Fixture") }, "Claude's versions are previewed")
        for index in 0..<3 { XCTAssertTrue(app.buttons["ai.variant.\(index)"].exists, "Version \(["A", "B", "C"][index]) is offered") }
        XCTAssertTrue(app.buttons["ai.variant.3"].exists, "“As is” compares with the part as it is now")
        let third = app.buttons["ai.variant.2"]
        sheetReveal(third, anchor: "variants.part", in: app)
        third.tap()
        XCTAssertTrue(eventually { third.isSelected })
        XCTAssertTrue(any(app, "ai.row.0").exists, "The preview lists what changes")
        // 58: the result stays a solid card; Listen and Apply float on glass under it.
        XCTAssertGreaterThanOrEqual(apply.frame.minY, any(app, "ai.cost").frame.maxY, "Apply sits under the result card")
        shoot("57ai-variants")
        sheetReveal(apply, anchor: "variants.part", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.buttons["variants.close"].exists }, "Keep closes the sheet")
        undo(app)
        XCTAssertTrue(eventually { !self.canUndo(app) }, "One Undo brings the part back")
    }

    @MainActor func testContinueTheIdeaAddsPartsAsOneUndo() {
        let app = launch()
        XCTAssertTrue(eventually { self.sectionCount(app) == 1 }, "The demo is one part")
        selectBar(3, then: "grid.selection.continue", in: app)
        XCTAssertTrue(any(app, "continue.scope").waitForExistence(timeout: 10), "Continue is offered at the song's last bar")
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "The continuation is made on this iPhone at once")
        let claude = app.buttons["continue.claude"]
        sheetReveal(claude, anchor: "continue.scope", in: app)
        claude.tap()
        XCTAssertTrue(eventually { self.text(self.any(app, "ai.explanation")).contains("Fixture") })
        XCTAssertTrue(app.buttons["ai.listen"].exists, "The new parts can be heard first")
        shoot("57ai-continue")
        sheetReveal(apply, anchor: "continue.scope", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.buttons["continue.close"].exists })
        XCTAssertTrue(eventually { self.sectionCount(app) > 1 }, "New parts after the song: \(sectionCount(app))")
        undo(app)
        XCTAssertTrue(eventually { self.sectionCount(app) == 1 }, "One Undo removes them all")
    }

    // MARK: Words

    @MainActor func testChangeBarsInWordsWithAHintChip() {
        let app = launch()
        XCTAssertFalse(canUndo(app))
        selectBar(1, then: "grid.selection.words", in: app)
        XCTAssertTrue(any(app, "edit.scope").waitForExistence(timeout: 10), "Change… opens on the selected bar")
        XCTAssertTrue(any(app, "edit.scope").label.contains("Bar 2"), any(app, "edit.scope").label)
        let make = app.buttons["edit.make"], apply = app.buttons["ai.apply"]
        XCTAssertFalse(make.isEnabled, "Nothing to make without words")

        app.buttons["edit.hint.0"].tap()
        XCTAssertTrue(eventually { self.text(self.any(app, "edit.field")) == "darker" }, "A hint fills in the words")
        make.tap()
        let choice = app.buttons["edit.choice.0"]
        if choice.waitForExistence(timeout: 2) { choice.tap() }
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "The words are understood on this iPhone")
        XCTAssertTrue(any(app, "ai.cost").label.contains("On this iPhone"), any(app, "ai.cost").label)
        XCTAssertTrue(any(app, "ai.row.0").exists, "Every change is listed")

        // Other words: the old preview goes, Make comes back.
        let brighter = app.buttons["edit.hint.1"]
        sheetReveal(brighter, anchor: "edit.scope", in: app)
        brighter.tap()
        XCTAssertTrue(eventually { !apply.exists && make.exists }, "The preview of “darker” is not applied to “brighter”")
        make.tap()
        if choice.waitForExistence(timeout: 2) { choice.tap() }
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        shoot("57ai-bar-edit")
        sheetReveal(apply, anchor: "edit.scope", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.buttons["edit.close"].exists }, "Apply closes the sheet")
        undo(app)
        XCTAssertTrue(eventually { !self.canUndo(app) }, "One Undo brings the bar back")
    }

    @MainActor func testLyricsBecomeTheFormFromTheLyricsSheet() {
        let app = launch("notes")
        openLyrics(app)
        enter("Walking down the empty street\nListening to the steady beat\n\nHold me now and hold me near\nEvery night I want you here", into: app.textViews["lyrics.text"])
        let form = app.buttons["lyrics.form"]
        reveal(form, in: app)
        form.tap()
        let editor = app.textViews["lyricsform.text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Form from lyrics opens over the Lyrics sheet")
        XCTAssertTrue(text(editor).contains("Walking down"), "It starts with the words being written: \(text(editor))")
        XCTAssertTrue(app.buttons["lyricsform.mode.0"].isSelected, "A song with music keeps its parts: attach")
        let make = app.buttons["lyricsform.make"]
        sheetReveal(make, anchor: "lyricsform.text", in: app)
        make.tap()
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "The form is made on this iPhone")
        XCTAssertTrue(any(app, "ai.row.0").exists, "Each part is listed with its first line")
        shoot("57ai-lyrics-form")
        sheetReveal(apply, anchor: "lyricsform.text", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !editor.exists && !app.buttons["lyrics.close"].exists }, "Apply closes both sheets")

        // The first part now carries the first stanza.
        let notes = app.buttons["notes.open"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        openLyrics(app)
        XCTAssertTrue(eventually { self.text(app.textViews["lyrics.text"]).contains("Walking down") }, "The words were attached: \(text(app.textViews["lyrics.text"]))")
    }

    @MainActor func testRhymesFromTheLyricsSheetReplaceALine() {
        let app = launch("notes")
        openLyrics(app)
        let lyrics = app.textViews["lyrics.text"]
        enter("I walk alone on empty streets\nMy heart is racing with the drum", into: lyrics)
        let rhymes = app.buttons["lyrics.rhymes"]
        reveal(rhymes, in: app)
        rhymes.tap()
        let second = app.buttons["rhyme.line.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 10), "The stanza's lines are listed")
        XCTAssertTrue(eventually { second.isSelected }, "The second line is the one to change")
        XCTAssertEqual(text(app.textFields["rhyme.word"]), "streets", "It rhymes with the line before")
        XCTAssertTrue(app.buttons["rhyme.word.0"].exists || any(app, "rhyme.none").exists, "Rhymes from this iPhone, or a note that there are none")
        let claude = app.buttons["rhyme.claude"]
        sheetReveal(claude, anchor: "rhyme.line.0", in: app)
        XCTAssertTrue(claude.isEnabled)
        claude.tap()
        let use = app.buttons["rhyme.use.0"]
        XCTAssertTrue(use.waitForExistence(timeout: 10), "Claude suggests whole lines")
        XCTAssertTrue(app.buttons["rhyme.claude.word.0"].exists, "and more words")
        shoot("57ai-rhymes")
        sheetReveal(use, anchor: "rhyme.line.0", in: app)
        use.tap()
        XCTAssertTrue(eventually { second.label.contains("quiet streets") }, "The line is replaced: \(second.label)")
        app.buttons["rhyme.close"].tap()
        XCTAssertTrue(eventually { self.text(lyrics).contains("We dance along the quiet streets") }, "The Lyrics sheet has the new line: \(text(lyrics))")
        XCTAssertTrue(text(lyrics).hasPrefix("I walk alone on empty streets"), "The first line stays")
    }

    @MainActor func testExplainMySongAtBothLevelsAndWithClaude() {
        let app = launch()
        tool(app, "tools.explain", in: "tools.understand", title: "Understand")
        let summary = any(app, "explain.summary"), cost = any(app, "ai.cost")
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "The song is explained on this iPhone at once")
        XCTAssertTrue(cost.label.contains("On this iPhone"), cost.label)
        let simple = app.buttons["explain.level.0"], musician = app.buttons["explain.level.1"]
        XCTAssertTrue(musician.isSelected, "Musician is the default level")
        simple.tap()
        XCTAssertTrue(eventually { simple.isSelected })
        XCTAssertFalse(summary.label.isEmpty)

        let claude = app.buttons["explain.claude"]
        sheetReveal(claude, anchor: "explain.summary", in: app)
        claude.tap()
        XCTAssertTrue(eventually { summary.label.hasPrefix("Fixture") }, "Claude adds detail: \(summary.label)")
        XCTAssertEqual(cost.label, "Test answer")
        shoot("57ai-explain")
        // The level always applies: Claude's answer was for Simple.
        sheetReveal(musician, anchor: "explain.summary", in: app)
        musician.tap()
        XCTAssertTrue(eventually { musician.isSelected && !summary.label.hasPrefix("Fixture") }, "Musician level on this iPhone: \(summary.label)")
        XCTAssertTrue(cost.label.contains("On this iPhone"), cost.label)

        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'explain.apply.'")).firstMatch
        if suggestion.exists {
            sheetReveal(suggestion, anchor: "explain.summary", in: app)
            suggestion.tap()
            app.buttons["explain.close"].tap()
            XCTAssertTrue(eventually { self.canUndo(app) }, "A suggestion is applied as one Undo")
        }
    }

    @MainActor func testArrangementDoctorFixIsOneUndo() {
        let app = launch()
        XCTAssertTrue(eventually { self.sectionCount(app) == 1 })
        tool(app, "tools.doctor", in: "tools.understand", title: "Understand")
        XCTAssertTrue(any(app, "doctor.energy").waitForExistence(timeout: 10) || any(app, "doctor.clean").exists, "The doctor checks the song on this iPhone")
        let claude = app.buttons["doctor.claude"]
        sheetReveal(claude, anchor: "doctor.style", in: app)
        claude.tap()
        let verdict = any(app, "doctor.verdict")
        XCTAssertTrue(eventually { verdict.exists && verdict.label.contains("Fixture") }, "Claude's second opinion has a verdict")
        XCTAssertTrue(any(app, "doctor.fix.0.0").exists, "The finding comes with a fix")
        XCTAssertTrue(any(app, "ai.cost").label == "Test answer")
        let check = app.buttons["doctor.check.0"]
        sheetReveal(check, anchor: "doctor.style", in: app)
        check.tap()
        XCTAssertTrue(eventually { check.isSelected })
        let apply = app.buttons["doctor.apply"]
        sheetReveal(apply, anchor: "doctor.style", in: app)
        shoot("57ai-doctor")
        apply.tap()
        XCTAssertTrue(eventually { !apply.exists }, "Nothing is ticked after applying")
        app.buttons["doctor.close"].tap()
        XCTAssertTrue(eventually { self.sectionCount(app) == 2 }, "The calm outro is a new part: \(sectionCount(app))")
        undo(app)
        XCTAssertTrue(eventually { self.sectionCount(app) == 1 && !self.canUndo(app) }, "One Undo takes the fix back")
    }

    @MainActor func testMixInWordsFromTheMixerAppliesAsOneUndo() {
        let app = launch("mixer")
        XCTAssertFalse(canUndo(app))
        let say = app.buttons["mixer.say"]
        XCTAssertTrue(say.waitForExistence(timeout: 10), "The mixer offers Mix in words")
        say.tap()
        let chip = app.buttons["mixwords.chip.0"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.tap()
        XCTAssertTrue(eventually { self.text(self.any(app, "mixwords.say")) == "drums softer" })
        app.buttons["mixwords.make"].tap()
        let change = any(app, "mixwords.change.0")
        XCTAssertTrue(change.waitForExistence(timeout: 10), "The words become a mix change on this iPhone")
        XCTAssertTrue(any(app, "ai.cost").label.contains("On this iPhone"))
        XCTAssertTrue(app.buttons["mixwords.listen"].exists, "The change can be heard first")
        shoot("57ai-mix-words")
        let apply = app.buttons["mixwords.apply"]
        sheetReveal(apply, anchor: "mixwords.say", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !change.exists }, "Applied: the list clears")
        app.buttons["mixwords.close"].tap()
        XCTAssertTrue(eventually { !app.buttons["mixwords.close"].exists })
        undo(app)
        XCTAssertTrue(eventually { !self.canUndo(app) }, "The mix change was one Undo")
    }

    @MainActor func testWordsForSharingTitleChipsCopyAndSave() {
        let app = launch()
        app.buttons["export.open"].tap()
        let publish = app.buttons["export.publish"]
        XCTAssertTrue(publish.waitForExistence(timeout: 10))
        reveal(publish, in: app)
        publish.tap()
        let first = app.buttons["publish.title.0"], second = app.buttons["publish.title.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "Title ideas are written on this iPhone at once")
        XCTAssertTrue(any(app, "ai.cost").label.contains("On this iPhone"))
        let claude = app.buttons["publish.claude"]
        sheetReveal(claude, anchor: "publish.description", in: app)
        claude.tap()
        XCTAssertTrue(eventually { first.label == "Low Tide" && second.label == "Open Hands" }, "Claude's titles, duplicates removed: \(first.label), \(second.label)")
        XCTAssertFalse(app.buttons["publish.title.2"].exists, "“Low Tide” is offered once")
        sheetReveal(second, anchor: "publish.description", in: app)
        second.tap()
        XCTAssertTrue(eventually { second.isSelected && !first.isSelected })
        XCTAssertTrue(text(app.textViews["publish.description"]).contains("Fixture"))
        let copy = app.buttons["publish.copy.title"]
        sheetReveal(copy, anchor: "publish.description", in: app)
        copy.tap()
        // A tap that lands while the sheet is still settling after the scroll only stops it.
        // The badge shows for 2.5 s: assert on the wait that saw it (a second wait could miss it).
        var confirmed = any(app, "publish.copied").waitForExistence(timeout: 3)
        if !confirmed { copy.tap(); confirmed = any(app, "publish.copied").waitForExistence(timeout: 5) }
        XCTAssertTrue(confirmed, "Copying is confirmed on the sheet")
        XCTAssertTrue(app.buttons["publish.send"].exists, "Share… hands the text to the share sheet")
        shoot("57ai-publish")
        let rename = app.switches["publish.rename"]
        sheetReveal(rename, anchor: "publish.description", in: app)
        switchOn(rename)
        let save = app.buttons["publish.save"]
        sheetReveal(save, anchor: "publish.description", in: app)
        save.tap()
        XCTAssertTrue(eventually { !app.buttons["publish.close"].exists }, "Save closes the sheet")
        // The song's name is plain text in the portrait header (a button in landscape).
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Open Hands"))
        XCTAssertTrue(eventually { named.count > 0 }, "The song is renamed")
        undo(app)
        XCTAssertTrue(eventually { named.count == 0 && !self.canUndo(app) }, "One Undo brings the name and words back")
    }

    // MARK: Learning

    @MainActor func testRhythmTrainerScoresACannedTake() {
        let app = launch("jam", ["--trainer-fixture"])
        let options = app.buttons["Drum recording options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        let open = app.buttons["trainer.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Jam's options open the rhythm trainer")
        open.tap()
        let exercise = app.buttons["trainer.exercise.dum-tak"]
        XCTAssertTrue(exercise.waitForExistence(timeout: 10), "The exercises are listed")
        exercise.tap()
        XCTAssertTrue(any(app, "trainer.lane").waitForExistence(timeout: 5), "The pattern is shown as a lane")
        XCTAssertTrue(any(app, "trainer.ding").exists, "Dum is the ding of the handpan map")
        let start = app.buttons["trainer.start"]
        reveal(start, in: app)
        start.tap()
        let score = any(app, "trainer.score")
        XCTAssertTrue(score.waitForExistence(timeout: 10), "The take is scored")
        XCTAssertTrue(any(app, "trainer.tip").exists, "with a tip")
        XCTAssertTrue(any(app, "trainer.strip").exists, "and the timing strip")
        XCTAssertTrue(app.buttons["trainer.again"].exists)
        shoot("57ai-trainer")
        app.buttons["trainer.back"].tap()
        XCTAssertTrue(exercise.waitForExistence(timeout: 5), "Back to the exercises")
    }

    @MainActor func testHarmonyTeacherCheckGivesAVerdict() {
        let app = launch()
        tool(app, "tools.teacher", in: "tools.learn", title: "Learn")
        XCTAssertTrue(any(app, "teacher.rule.0").waitForExistence(timeout: 10), "The lesson's exercise is listed")
        let check = app.buttons["teacher.check"]
        sheetReveal(check, anchor: "teacher.rule.0", in: app)
        XCTAssertTrue(check.isEnabled)
        check.tap()
        let verdict = any(app, "teacher.verdict")
        XCTAssertTrue(verdict.waitForExistence(timeout: 10), "The check gives a verdict")
        XCTAssertTrue(["Passed", "Almost", "Not yet"].contains { verdict.label.contains($0) }, "The rules decide: \(verdict.label)")
        XCTAssertTrue(text(any(app, "teacher.praise")).contains("Fixture"), "Claude writes the notes")
        XCTAssertTrue(any(app, "teacher.note.0").exists, "Notes are given bar by bar")
        XCTAssertEqual(any(app, "ai.cost").label, "Test answer")
        shoot("57ai-teacher")
    }

    @MainActor func testBandSheetPagesNotesAndSharing() {
        let app = launch()
        tool(app, "tools.bandsheet")
        XCTAssertTrue(any(app, "bandsheet.header").waitForExistence(timeout: 10), "The band sheet previews the song")
        XCTAssertTrue(any(app, "bandsheet.part.0").exists, "Each part is laid out in bars")
        let a4 = app.buttons["bandsheet.page.0"], letter = app.buttons["bandsheet.page.1"]
        XCTAssertTrue(letter.isSelected, "US English starts on Letter")
        a4.tap()
        XCTAssertTrue(eventually { a4.isSelected && !letter.isSelected })
        letter.tap()
        XCTAssertTrue(eventually { letter.isSelected })
        let pdf = app.buttons["bandsheet.share.pdf"], xml = app.buttons["bandsheet.share.xml"]
        XCTAssertTrue(pdf.exists && pdf.isEnabled, "Share PDF")
        XCTAssertTrue(pdf.isHittable && xml.isHittable, "The share buttons float on the sheet's bar")
        XCTAssertTrue(xml.exists && xml.isEnabled, "Share MusicXML")

        let claude = app.buttons["bandsheet.claude"]
        sheetReveal(claude, anchor: "bandsheet.header", in: app)
        claude.tap()
        let use = app.buttons["ai.apply"]
        XCTAssertTrue(use.waitForExistence(timeout: 10), "Claude writes notes for each player")
        XCTAssertTrue(any(app, "ai.row.0").exists)
        XCTAssertEqual(any(app, "ai.cost").label, "Test answer")
        sheetReveal(use, anchor: "bandsheet.header", in: app)
        use.tap()
        XCTAssertTrue(app.buttons["bandsheet.notes.reset"].waitForExistence(timeout: 5), "Claude's notes are on the sheet")
        shoot("57ai-band-sheet")

        pdf.tap()
        XCTAssertTrue(eventually { !app.buttons["bandsheet.close"].exists }, "Sharing closes the band sheet")
        let share = app.otherElements["ActivityListView"]
        XCTAssertTrue(share.waitForExistence(timeout: 20) || app.buttons["Copy"].exists || app.buttons["Save to Files"].exists || app.staticTexts["Save to Files"].exists,
                      "The PDF goes to the share sheet")
    }

    // MARK: Failure

    @MainActor func testClaudeOfflineShowsTheErrorAndThisIPhoneStillWorks() {
        let app = launch("grid", ["--ai-fixture-fail=offline"])
        XCTAssertFalse(canUndo(app))
        tool(app, "tools.melody", in: "tools.create", title: "Create")
        XCTAssertTrue(any(app, "melody.scope").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ai.apply"].waitForExistence(timeout: 10), "The version on this iPhone needs no network")
        let claude = app.buttons["melody.claude"]
        sheetReveal(claude, anchor: "melody.scope", in: app)
        claude.tap()
        let error = any(app, "ai.error"), offline = app.buttons["ai.offline"]
        XCTAssertTrue(error.waitForExistence(timeout: 10), "Claude can't be reached: the reason is shown")
        XCTAssertTrue(offline.exists, "with a way out on this iPhone")
        XCTAssertFalse(app.buttons["ai.apply"].exists, "Nothing to apply from a failed request")
        shoot("57ai-offline")
        sheetReveal(offline, anchor: "melody.scope", in: app)
        offline.tap()
        let apply = app.buttons["ai.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "Do it on this iPhone makes the variants")
        XCTAssertFalse(error.exists)
        XCTAssertTrue(any(app, "ai.cost").label.contains("On this iPhone"))
        sheetReveal(apply, anchor: "melody.scope", in: app)
        apply.tap()
        XCTAssertTrue(eventually { !app.buttons["melody.close"].exists })
        XCTAssertTrue(eventually { self.canUndo(app) }, "The melody from this iPhone is applied")
    }
}
