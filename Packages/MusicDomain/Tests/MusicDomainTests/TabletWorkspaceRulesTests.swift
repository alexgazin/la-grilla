import Testing
import Foundation
@testable import MusicDomain

/// 66 · The iPad workspace of the December 2026 guidelines report: the canvas beside the sidebar, the number keys'
/// chords, Apple Pencil's notes, the windows, and the menu bar's new commands.
struct TabletWorkspaceRulesTests {
    // MARK: The canvas beside the sidebar

    @Test func theCanvasNarrowsButNeverBecomesTheIPhoneTree() {
        #expect(TabletLayout.canvas(window: .phone, width: 1_366) == .phone, "a narrow window keeps the iPhone tree")
        #expect(TabletLayout.canvas(window: .wide, width: 1_366) == .wide)
        // 13″ landscape with the 300 pt sidebar: 1,066 pt of canvas is a regular canvas, not a phone.
        #expect(TabletLayout.canvas(window: .wide, width: 1_366 - TabletLayout.sidebarWidth) == .regular)
        // 11″ portrait with the sidebar (520 pt) and a folding screen's narrow half stay on the tablet tree.
        #expect(TabletLayout.canvas(window: .regular, width: 820 - TabletLayout.sidebarWidth) == .regular)
        #expect(TabletLayout.canvas(window: .regular, width: 0) == .regular)
        #expect(TabletLayout.canvas(window: .regular, width: .nan) == .regular)
    }

    @Test func theGridKeepsAnEvenNumberOfBarsAcross() {
        // iPhone Duo (HIG, Sept 2026): grids read best with an even number of columns across a fold.
        for layout in [TabletLayout.phone, .regular, .wide] { #expect(GridMetrics.metrics(for: layout).barsAcross % 2 == 0) }
    }

    // MARK: Number keys write chords

    @Test func degreeKeysWriteTheKeysChords() throws {
        let c = try #require(DegreeEntry.chord(degree: 1, keyRoot: 0, minor: false))
        #expect(c.root == 0 && c.quality == .major)
        let g = try #require(DegreeEntry.chord(degree: 5, keyRoot: 0, minor: false))
        #expect(g.root == 7 && g.quality == .major)
        let iiDim = try #require(DegreeEntry.chord(degree: 2, keyRoot: 9, minor: true))
        #expect(iiDim.root == 11 && iiDim.quality == .dim, "A minor: ii is B diminished")
        #expect(DegreeEntry.chord(degree: 0, keyRoot: 0, minor: false) == nil)
        #expect(DegreeEntry.chord(degree: 8, keyRoot: 0, minor: false) == nil)
        for degree in 1...7 {
            let action = try #require(TabletShortcut.Action.degree(degree))
            #expect(action.degree == degree)
            #expect(TabletShortcuts.shortcut(action).chord == .init(.character(Character(String(degree)))), "the plain key \(degree)")
            #expect(TabletShortcuts.shortcut(action).menu == .chords)
        }
        #expect(TabletShortcut.Action.grid.degree == nil)
    }

    /// 84: what turns something on and off, writes a chord or opens a screen runs once per press, however long the key is held.
    @Test func onlyStepsRepeatWhileAKeyIsHeld() {
        let repeating = TabletShortcuts.all.map(\.action).filter(\.repeatsWhileHeld)
        #expect(Set(repeating) == [.undo, .redo, .barBack, .barForward, .zoomIn, .zoomOut])
        for toggle in [TabletShortcut.Action.playStop, .drumTake, .loop, .inspector, .sidebar, .keyboard, .focusSection, .muteSelected, .soloSelected, .degree5, .pasteBars, .deleteClip] {
            #expect(!toggle.repeatsWhileHeld, "\(toggle) once per press")
        }
    }

    @Test func degreeKeysStartAtTheBarUnderThePlayhead() throws {
        let verse = Section(name: "Verse", start: 0, length: 8 * barTicks)
        let chorus = Section(name: "Chorus", start: 8 * barTicks, length: 4 * barTicks)
        let atStart = try #require(DegreeEntry.start(playheadTick: 0, sections: [verse, chorus]))
        #expect(atStart.sectionID == verse.id && atStart.beat == 0)
        let midBar3 = try #require(DegreeEntry.start(playheadTick: 2 * barTicks + 1_000, sections: [verse, chorus]))
        #expect(midBar3.sectionID == verse.id && midBar3.beat == 8, "bar 3 of the verse starts on beat 8")
        let inChorus = try #require(DegreeEntry.start(playheadTick: 9 * barTicks + 5, sections: [verse, chorus]))
        #expect(inChorus.sectionID == chorus.id && inChorus.beat == 4)
        let past = try #require(DegreeEntry.start(playheadTick: 40 * barTicks, sections: [verse, chorus]))
        #expect(past.sectionID == verse.id && past.beat == 0, "outside the song: the first part")
        #expect(DegreeEntry.start(playheadTick: 0, sections: []) == nil)
    }

    // MARK: Apple Pencil

    /// Two octaves from `low`, every key, 24 pt rows (the roll's All).
    private func allRows(_ low: Int) -> PianoRollRows { PianoRollFold.all.rows(low: low, notes: [], scale: []) }

    @Test func aPencilStrokeDrawsANoteAsLongAsTheStroke() throws {
        // A 4/4 bar is 160 pt wide here; a 16th step is 240 ticks = 10 pt. The top row is low + 23.
        let rows = allRows(48)
        let note = try #require(PencilNoteDrawing.stroke(startX: 23, startY: 30, endX: 61, barWidth: 160, rows: rows, step: 240, patternLength: 4 * barTicks))
        #expect(note == .init(tick: 480, pitch: 48 + 22, duration: 960), "starts in its step (20–30 pt), ends at the nearest step (≈ 60 pt)")
        let dot = try #require(PencilNoteDrawing.stroke(startX: 23, startY: 0, endX: 23, barWidth: 160, rows: rows, step: 240, patternLength: 4 * barTicks))
        #expect(dot.duration == 240 && dot.pitch == 71, "a touch without travel draws one step")
        let backwards = try #require(PencilNoteDrawing.stroke(startX: 100, startY: 0, endX: 10, barWidth: 160, rows: rows, step: 240, patternLength: 4 * barTicks))
        #expect(backwards.duration == 240)
        let clipped = try #require(PencilNoteDrawing.stroke(startX: 630, startY: 0, endX: 2_000, barWidth: 160, rows: rows, step: 240, patternLength: 4 * barTicks))
        #expect(clipped.tick == 15_120 && clipped.tick + clipped.duration == 4 * barTicks, "never past the pattern's end")
        #expect(PencilNoteDrawing.stroke(startX: 10, startY: 24 * 24 + 1, endX: 40, barWidth: 160, rows: rows, step: 240, patternLength: barTicks) == nil, "below the rows")
        #expect(PencilNoteDrawing.stroke(startX: 10, startY: -1, endX: 40, barWidth: 160, rows: rows, step: 240, patternLength: barTicks) == nil)
        #expect(PencilNoteDrawing.stroke(startX: 10, startY: 10, endX: 40, barWidth: 0, rows: rows, step: 240, patternLength: barTicks) == nil)
        let high = try #require(PencilNoteDrawing.stroke(startX: 0, startY: 0, endX: 0, barWidth: 160, rows: allRows(120), step: 240, patternLength: barTicks))
        #expect(high.pitch == 127, "pitches stay MIDI (the window stops at 104–127)")
    }

    @Test func aPencilStrokeOnFoldedRowsLandsOnAShownRow() throws {
        // C major from C4: Scale shows the 14 scale keys of the two octaves (B5 down to C4), 41 pt each.
        let scale: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
        let rows = PianoRollFold.scale.rows(low: 60, notes: [], scale: scale)
        #expect(rows.pitches.count == 14 && rows.rowHeight == 41)
        let top = try #require(PencilNoteDrawing.stroke(startX: 0, startY: 40, endX: 10, barWidth: 160, rows: rows, step: 240, patternLength: barTicks))
        #expect(top.pitch == 83, "the first row is B5")
        let second = try #require(PencilNoteDrawing.stroke(startX: 0, startY: 41, endX: 10, barWidth: 160, rows: rows, step: 240, patternLength: barTicks))
        #expect(second.pitch == 81, "the next row is A5: A♯5, folded away, is never drawn")
        for y in stride(from: 0.0, to: rows.height, by: 7) {
            let note = try #require(PencilNoteDrawing.stroke(startX: 0, startY: y, endX: 10, barWidth: 160, rows: rows, step: 240, patternLength: barTicks))
            #expect(rows.contains(note.pitch) && scale.contains(note.pitch % 12), "every stroke lands on a shown row")
        }
        #expect(PencilNoteDrawing.stroke(startX: 0, startY: rows.height, endX: 10, barWidth: 160, rows: rows, step: 240, patternLength: barTicks) == nil, "below the last row")
        // In use: only the part's pitches, each row as tall as the roll allows (48 pt at most).
        let used = [NoteEvent(tick: 0, duration: 480, pitch: 64), NoteEvent(tick: 480, duration: 480, pitch: 67)]
        let inUse = PianoRollFold.inUse.rows(low: 60, notes: used, scale: scale)
        #expect(inUse.pitches == [67, 64] && inUse.rowHeight == 48)
        #expect(PencilNoteDrawing.stroke(startX: 0, startY: 47, endX: 0, barWidth: 160, rows: inUse, step: 240, patternLength: barTicks)?.pitch == 67)
        #expect(PencilNoteDrawing.stroke(startX: 0, startY: 48, endX: 0, barWidth: 160, rows: inUse, step: 240, patternLength: barTicks)?.pitch == 64)
        #expect(PencilNoteDrawing.stroke(startX: 0, startY: 96, endX: 0, barWidth: 160, rows: inUse, step: 240, patternLength: barTicks) == nil)
    }

    @Test func pencilHoverShowsTheNoteATapWouldAdd() throws {
        let rows = allRows(48)
        let preview = try #require(PencilNoteDrawing.tap(x: 26, y: 50, barWidth: 160, rows: rows, step: 240, patternLength: 4 * barTicks))
        // The roll's tap inserts NoteEvent(tick: 624, duration: 480) and NoteEditing.insert snaps it to 720.
        #expect(preview == .init(tick: NoteEditing.snapped(624, step: 240, length: 4 * barTicks, duration: 480), pitch: 48 + 21, duration: 480))
        #expect(PencilNoteDrawing.tap(x: 10, y: 24 * 24, barWidth: 160, rows: rows, step: 240, patternLength: barTicks) == nil)
        // On folded rows the preview is the row's pitch, as the roll's own tap (`rows.pitch(atY:)`).
        let folded = PianoRollFold.scale.rows(low: 60, notes: [], scale: [0, 2, 4, 5, 7, 9, 11])
        #expect(PencilNoteDrawing.tap(x: 0, y: 100, barWidth: 160, rows: folded, step: 240, patternLength: barTicks)?.pitch == folded.pitch(atY: 100))
    }

    // MARK: Windows

    @Test func oneWindowHoldsTheStudio() {
        var roster = TabletWindowRoster()
        #expect(roster.holdsStudio("main", main: true) && !roster.holdsStudio("song", main: false), "before any window appears")
        roster.connect("main")
        #expect(roster.live == "main")
        roster.connect("song")
        #expect(roster.live == "main", "a restored window waits")
        #expect(!roster.holdsStudio("song", main: false) && roster.holdsStudio("main", main: true))
        roster.activate("song")
        #expect(roster.live == "main", "coming to the front does not take the studio")
        roster.claim("song")
        #expect(roster.live == "song" && !roster.holdsStudio("main", main: true), "Work on it here")
        roster.activate("main")
        roster.disconnect("song")
        #expect(roster.live == "main", "closing the studio's window hands it to the window in front")
        roster.disconnect("main")
        #expect(roster.live == nil && roster.windows.isEmpty)
        roster.activate("third")
        #expect(roster.live == "third", "the next window in front takes it")
    }

    // MARK: The menu bar

    @Test func theNewCommandsUseTheStandardKeys() {
        #expect(TabletShortcuts.shortcut(.sidebar).chord == .init(.character("s"), [.command, .control]), "⌃⌘S shows the sidebar")
        #expect(TabletShortcuts.shortcut(.newWindow).chord == .init(.character("n"), [.command, .option]), "⌥⌘N: New Window")
        #expect(TabletShortcuts.shortcut(.newWindow).menu == .file && TabletShortcuts.shortcut(.sidebar).menu == .view)
        #expect(TabletShortcuts.menu(.chords).count == 7)
        // The degree keys are plain (text fields keep them while they edit) and are not notes of musical typing.
        for shortcut in TabletShortcuts.menu(.chords) { #expect(shortcut.isPlain && !shortcut.yieldsToMusicalTyping) }
    }
}
