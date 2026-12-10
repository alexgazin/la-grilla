import Foundation

// MARK: - 66 · The iPad workspace rules (December 2026 guidelines report: «iPad: окна, inspector, меню и клавиатура»,
// «iPhone Duo и складные экраны»). Pure, so the Linux tests pin them (`TabletWorkspaceRulesTests`): the canvas class
// beside the songs-and-parts sidebar, the number keys' chords, Apple Pencil's notes and which window holds the studio.

extension TabletLayout {
    /// The sidebar of songs and parts (`NavigationSplitView`'s sidebar column).
    public static let sidebarWidth = 300.0

    /// The class of the canvas in the split view's detail column. The window's width picks the shell (`decide`);
    /// inside the tablet shell the canvas follows its own width, but it never falls back to the iPhone tree: showing
    /// the sidebar, opening the inspector or a window resized (or a screen folded) at run time narrows the canvas and
    /// changes its metrics, never the view tree.
    public static func canvas(window: TabletLayout, width: Double) -> TabletLayout {
        guard window.isTablet else { return .phone }
        return width.isFinite && width >= wideWidth ? .wide : .regular
    }
}

/// Number keys 1–7 write the key's chord on that degree (Hookpad's degree keys), in the Grid's quick entry.
public enum DegreeEntry {
    /// Where a number key writes when quick entry has no cursor yet: the bar under the playhead, in its part (the
    /// first part when the playhead is outside the song). Beats are quarter notes from the part's start, as in the
    /// Grid's quick-entry cursor.
    public static func start(playheadTick: Int, sections: [Section]) -> (sectionID: UUID, beat: Int)? {
        guard let first = sections.first else { return nil }
        let tick = max(0, playheadTick)
        guard let part = sections.first(where: { $0.start <= tick && tick < $0.start + $0.length }) else { return (first.id, 0) }
        return (part.id, (tick - part.start) / barTicks * 4)
    }

    /// The chord a degree key writes: the key's diatonic chord on that degree, nil outside 1–7.
    public static func chord(degree: Int, keyRoot: Int, minor: Bool) -> Chord? {
        let chords = SongFormBrief.diatonic(keyRoot: keyRoot, minor: minor)
        guard (1...chords.count).contains(degree) else { return nil }
        return chords[degree - 1]
    }
}

/// Apple Pencil in the piano roll: a stroke draws a note while fingers keep scrolling. The rows are the roll's own
/// (`PianoRollRows`: every key, the key's scale or the pitches in use, the highest at the top, each `rowHeight` tall),
/// so a stroke on folded rows lands on the row it starts in, never on a pitch that is folded away. The stroke's start
/// is the note's step and row; its length is how far the stroke goes, in whole steps (at least one). Hovering shows
/// the note a tap would add and never adds it (HIG Apple Pencil: hover previews, it never acts).
public enum PencilNoteDrawing {
    public struct Note: Equatable, Sendable {
        public let tick: Int
        public let pitch: Int
        public let duration: Int
        public init(tick: Int, pitch: Int, duration: Int) { self.tick = tick; self.pitch = pitch; self.duration = duration }
    }

    /// The note a stroke from (`startX`, `startY`) to `endX` draws, or nil when it starts outside the rows.
    public static func stroke(startX: Double, startY: Double, endX: Double, barWidth: Double, rows: PianoRollRows,
                              step: Int, patternLength: Int) -> Note? {
        guard barWidth > 0, step > 0, patternLength > 0, startX.isFinite, startY.isFinite, endX.isFinite,
              let pitch = pitch(y: startY, rows: rows) else { return nil }
        let ticksPerPoint = Double(barTicks) / barWidth
        let lastStep = max(0, (patternLength - 1) / step * step)
        let tick = min(lastStep, Int(max(0, startX) * ticksPerPoint) / step * step)
        let steps = max(1, Int(((max(0, endX) * ticksPerPoint - Double(tick)) / Double(step)).rounded()))
        return Note(tick: tick, pitch: pitch, duration: max(1, min(steps * step, patternLength - tick)))
    }

    /// The note a tap at (`x`, `y`) adds (the roll's own insert: two steps long, snapped like `NoteEditing.insert`).
    public static func tap(x: Double, y: Double, barWidth: Double, rows: PianoRollRows, step: Int, patternLength: Int) -> Note? {
        guard barWidth > 0, step > 0, patternLength > 0, x.isFinite, y.isFinite, let pitch = pitch(y: y, rows: rows) else { return nil }
        let duration = min(step * 2, patternLength)
        let tick = NoteEditing.snapped(Int(max(0, x) / barWidth * Double(barTicks)), step: step, length: patternLength, duration: duration)
        return Note(tick: tick, pitch: pitch, duration: duration)
    }

    /// The pitch of the shown row at `y`; nil above the first row or below the last.
    static func pitch(y: Double, rows: PianoRollRows) -> Int? {
        guard !rows.pitches.isEmpty, rows.rowHeight > 0, y >= 0, y < rows.height else { return nil }
        return rows.pitch(atY: y)
    }
}

/// 66 · Windows on iPad: every window keeps its song (a window per song, named after it), and one window at a time
/// holds the studio, because there is one audio engine and one session (BUILD61_ARCHITECT A4.1). The others show
/// their song until "Work on it here". Tokens are the windows' own ids (restored with the window).
public struct TabletWindowRoster: Equatable, Sendable {
    /// The window that holds the studio.
    public private(set) var live: String?
    /// Open windows, the one most recently in front last.
    public private(set) var windows: [String] = []

    public init() {}

    /// A window appeared. It takes the studio when no window holds it.
    public mutating func connect(_ token: String) {
        if !windows.contains(token) { windows.insert(token, at: 0) }
        if live == nil { live = token }
    }

    /// A window came to the front. It takes the studio only when no window holds it (the studio's window closed).
    public mutating func activate(_ token: String) {
        windows.removeAll { $0 == token }
        windows.append(token)
        if live == nil { live = token }
    }

    /// "Work on it here", or a window just opened for a song: this window takes the studio.
    public mutating func claim(_ token: String) {
        if !windows.contains(token) { windows.append(token) }
        live = token
    }

    /// A window closed. When it held the studio, the window most recently in front takes it.
    public mutating func disconnect(_ token: String) {
        windows.removeAll { $0 == token }
        if live == token { live = windows.last }
    }

    /// Whether this window shows the studio. Before any window has appeared, the app's main window does (so the
    /// first launch shows the studio from its first frame); a window opened for a song waits for its turn.
    public func holdsStudio(_ token: String, main: Bool) -> Bool {
        if let live { return live == token }
        return main
    }
}
