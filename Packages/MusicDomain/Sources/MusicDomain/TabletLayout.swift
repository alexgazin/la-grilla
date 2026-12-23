import Foundation

// MARK: - 61 · The iPad layout decision (BUILD61_ARCHITECT §A4.1, §A4.2; group I owns this file)
//
// `StudioView.body` switches once on `TabletLayout.decide`: every iPhone (Pro Max in landscape included, 932–956 pt
// wide) and every iPad window narrower than 700 pt get `.phone`, which renders today's view tree unchanged. iPad
// windows from 700 pt get the tablet shell: regular up to 1,099 pt, wide from 1,100. The inspector is a column from
// 1,000 pt and a sheet below. The idiom guard is what keeps iPhones out: a width-only rule would change them.
//
// Everything here is pure, so the Linux tests pin the numbers of design §4 (`TabletLayoutTests`): the Grid's metrics
// (`GridMetrics`, whose phone values are today's constants), the Mixer's strip widths, Jam's pads, the keyboard dock,
// musical typing and the menu-bar shortcuts (`TabletShortcuts`).
public enum TabletLayout: String, Equatable, Sendable {
    case phone, regular, wide

    public enum Idiom: Sendable { case phone, pad, other }

    /// Window widths (pt) where the classes change.
    public static let regularWidth = 700.0
    public static let wideWidth = 1_100.0
    /// From this width the inspector is a column beside the canvas; narrower it opens as a sheet.
    public static let inspectorColumnWidth = 1_000.0

    public static func decide(idiom: Idiom, width: Double, height: Double) -> TabletLayout {
        guard idiom == .pad, width.isFinite, height.isFinite, width >= regularWidth else { return .phone }
        return width >= wideWidth ? .wide : .regular
    }

    /// Whether an inspector panel stands as a column at this window width (only on the tablet shell).
    public static func inspectorIsColumn(layout: TabletLayout, width: Double) -> Bool {
        layout != .phone && width >= inspectorColumnWidth
    }
}

// MARK: - The shell (design §4.2, §4.6)

extension TabletLayout {
    /// The tablet shell is on screen (regular or wide).
    public var isTablet: Bool { self != .phone }

    /// The inspector column: 360 pt in a regular window from 1,000 pt, 400 pt in a wide one.
    public var inspectorWidth: Double { self == .wide ? 400 : 360 }

    /// The console capsule and the Grid's hint rail are centred and never wider than this.
    public static let consoleMaxWidth = 720.0

    /// Wide windows put the counter, Play, Rewind/Record/Loop and the tabs in one row; regular keeps the iPhone's
    /// two rows (transport above the tabs).
    public var consoleRows: Int { self == .wide ? 1 : 2 }

    /// The keyboard dock plays 3 octaves in a regular window and 4 in a wide one (design §4.4).
    public var keyboardOctaves: Int { self == .wide ? 4 : 3 }
}

// MARK: - Jam (design §4.4)

extension TabletLayout {
    /// Pads and steps side by side: only wide windows. Regular windows keep one column, pads above the steps.
    public var jamTwoColumns: Bool { self == .wide }

    /// Pad sizes: never above 132 pt (the far pad stays under the thumb), never below 110 in two columns.
    public static let jamPadRange = 110.0...132.0
    /// The pads' gap. It is the touch surface's own (`PadTouchView`), so taps map to the pad drawn.
    public static let jamPadGap = 8.0

    /// The side of one pad (pt) for the canvas width, or nil on the iPhone (Jam keeps its own layout there).
    /// Regular: 120 on an 11″ portrait canvas, 132 from 1,000 pt (13″ portrait). Wide: the left column (46 % of the
    /// canvas, less the margins) divided by four, between 110 and 132.
    public static func jamPadSide(layout: TabletLayout, canvasWidth: Double) -> Double? {
        guard layout.isTablet, canvasWidth.isFinite, canvasWidth > 0 else { return nil }
        guard layout == .wide else { return canvasWidth >= inspectorColumnWidth ? 132 : 120 }
        let column = canvasWidth * 0.46 - 2 * 18 - 3 * jamPadGap
        return min(jamPadRange.upperBound, max(jamPadRange.lowerBound, column / 4))
    }

    /// The width of the 4 × 4 pad grid for a pad side (four pads and three gaps).
    public static func jamPadGridWidth(side: Double) -> Double { 4 * side + 3 * jamPadGap }
}

// MARK: - Mixer (design §4.5)

extension TabletLayout {
    /// The strip widths a tablet tries, widest first. The iPhone keeps 120 and scrolls.
    public static let mixerStripWidths = [120.0, 104.0, 88.0]
    /// The console's side margins on the tablet (16 on the iPhone).
    public static let mixerTabletMargin = 12.0

    /// The width of one channel strip and of the master strip for the canvas width and the number of MIDI tracks.
    /// iPhone: 120 and 108, as today. Tablet: the widest of 120, 104, 88 at which every track and the master fit
    /// without scrolling (13″ landscape 120, 13″ portrait 104, 11″ portrait 88); when none fits, 88 and the strips
    /// scroll as on the iPhone. The master is 108, or 100 beside 88 pt strips. Audio and stem strips take the same
    /// width as the MIDI strips and come after them.
    public static func mixerStrips(layout: TabletLayout, canvasWidth: Double, tracks: Int) -> (strip: Double, master: Double) {
        guard layout.isTablet, canvasWidth.isFinite else { return (120, 108) }
        let usable = canvasWidth - 2 * mixerTabletMargin
        let count = Double(max(1, tracks))
        for width in mixerStripWidths where count * width + mixerMasterWidth(strip: width) <= usable {
            return (width, mixerMasterWidth(strip: width))
        }
        return (88, mixerMasterWidth(strip: 88))
    }

    public static func mixerMasterWidth(strip: Double) -> Double { strip <= 88 ? 100 : 108 }

    /// ⌥ while dragging a fader on the tablet: ×0.1 travel (design §4.5, §4.8).
    public static let fineFaderScale = 0.1
}

// MARK: - Grid (design §4.3)

/// The Grid's metrics by layout class. `phone` holds today's constants (`GridView`), so the iPhone draws the same
/// pixels; the tablet values are design §4.3.
public struct GridMetrics: Equatable, Sendable {
    /// Bars across the timeline by default (fewer when the song is shorter).
    public var barsAcross: Int
    /// The track-label column in a portrait (taller than wide) Grid.
    public var labelColumn: Double
    /// The track-label column in a landscape Grid.
    public var labelColumnLandscape: Double
    /// Lane heights before the iPhone's height scale and the density factor.
    public var harmonyLane: Double
    public var drumLane: Double
    public var bassLane: Double
    public var melodyLane: Double
    /// The narrowest default bar (pt); nil = `TimelineZoom`'s own bounds only.
    public var minimumBarWidth: Double?
    /// iPhone only: a landscape Grid compacts its lanes and folds the part chips into the band above the bars.
    /// The tablet has the height, so it keeps the portrait lanes and chips.
    public var compactsInLandscape: Bool
    /// iPhone only: lanes follow the visible height (`laneScale`); the tablet keeps the design's heights.
    public var scalesLanesWithHeight: Bool

    public init(barsAcross: Int, labelColumn: Double, labelColumnLandscape: Double, harmonyLane: Double, drumLane: Double,
                bassLane: Double, melodyLane: Double, minimumBarWidth: Double?, compactsInLandscape: Bool, scalesLanesWithHeight: Bool) {
        self.barsAcross = barsAcross
        self.labelColumn = labelColumn
        self.labelColumnLandscape = labelColumnLandscape
        self.harmonyLane = harmonyLane
        self.drumLane = drumLane
        self.bassLane = bassLane
        self.melodyLane = melodyLane
        self.minimumBarWidth = minimumBarWidth
        self.compactsInLandscape = compactsInLandscape
        self.scalesLanesWithHeight = scalesLanesWithHeight
    }

    /// Today's iPhone Grid: up to 4 bars, labels 72 (96 in landscape), lanes 132 / 100 / 92 / 64.
    public static let phone = GridMetrics(barsAcross: 4, labelColumn: 72, labelColumnLandscape: 96, harmonyLane: 132, drumLane: 100,
                                          bassLane: 92, melodyLane: 64, minimumBarWidth: nil, compactsInLandscape: true, scalesLanesWithHeight: true)
    /// iPad regular: 8 bars, labels 132, lanes 132 / 100 / 92 / 72, bars at least 72 pt.
    public static let regular = GridMetrics(barsAcross: 8, labelColumn: 132, labelColumnLandscape: 132, harmonyLane: 132, drumLane: 100,
                                            bassLane: 92, melodyLane: 72, minimumBarWidth: 72, compactsInLandscape: false, scalesLanesWithHeight: false)
    /// iPad wide: 16 bars, labels 148, lanes 120 / 92 / 84 / 64, bars at least 72 pt.
    public static let wide = GridMetrics(barsAcross: 16, labelColumn: 148, labelColumnLandscape: 148, harmonyLane: 120, drumLane: 92,
                                         bassLane: 84, melodyLane: 64, minimumBarWidth: 72, compactsInLandscape: false, scalesLanesWithHeight: false)

    public static func metrics(for layout: TabletLayout) -> GridMetrics {
        switch layout {
        case .phone: phone
        case .regular: regular
        case .wide: wide
        }
    }

    /// What the iPhone's lanes leave free of the visible height: the chips and the ruler above them, and the row of tools below (84: that
    /// row lies over the lanes and was not counted, so the bass lane's name and buttons were under it).
    static let aboveLanes = 155.0, toolsRow = 57.0

    /// The height scale of the iPhone's lanes: chords, drums and bass fill what is left. A short screen scrolls instead.
    public func laneScale(viewportHeight: Double) -> Double {
        guard scalesLanesWithHeight else { return 1 }
        return min(1.35, max(0.78, (viewportHeight - Self.aboveLanes - Self.toolsRow) / (harmonyLane + drumLane + bassLane)))
    }

    /// The label column for a Grid of this size.
    public func labelColumn(width: Double, height: Double) -> Double { width > height ? labelColumnLandscape : labelColumn }

    /// The default bar width: the timeline (viewport less the labels) shows `barsAcross` bars, or the whole song when
    /// it is shorter, never narrower than `minimumBarWidth`. The caller clamps with `TimelineZoom.clampedWidth`.
    /// On the iPhone this is exactly today's `(width - gutter) / min(4, max(1, bars))`.
    public func fittedBarWidth(viewportWidth: Double, labelColumn: Double, songBars: Int) -> Double {
        let width = (viewportWidth - labelColumn) / Double(min(barsAcross, max(1, songBars)))
        guard let minimumBarWidth else { return width }
        return max(minimumBarWidth, width)
    }
}

// MARK: - Musical typing (design §4.7: "Play from the keyboard")

/// The QWERTY row as a piano, GarageBand style: A S D F G H J K are the white keys from C, W E T Y U the black ones;
/// Z and X move an octave down and up.
public enum MusicalTyping {
    public static let offsets: [Character: Int] = [
        "a": 0, "w": 1, "s": 2, "e": 3, "d": 4, "f": 5, "t": 6, "g": 7, "y": 8, "h": 9, "u": 10, "j": 11, "k": 12
    ]
    public static let octaveDown: Character = "z"
    public static let octaveUp: Character = "x"
    /// The dock's lowest C stays between C1 and C7, as on the full-screen keyboard.
    public static let rootRange = 24...96

    /// Every key musical typing reads.
    public static var keys: Set<Character> { Set(offsets.keys).union([octaveDown, octaveUp]) }

    /// The MIDI pitch a key plays above `root` (the dock's lowest C), or nil for any other key.
    public static func pitch(for characters: String, root: Int) -> Int? {
        guard characters.count == 1, let key = characters.lowercased().first, let offset = offsets[key] else { return nil }
        let pitch = root + offset
        return (0...127).contains(pitch) ? pitch : nil
    }

    /// The root after Z (-1) or X (+1), kept in `rootRange`; nil for any other key.
    public static func root(after characters: String, from root: Int) -> Int? {
        guard characters.count == 1, let key = characters.lowercased().first else { return nil }
        let step = key == octaveDown ? -12 : key == octaveUp ? 12 : 0
        guard step != 0 else { return nil }
        return min(rootRange.upperBound, max(rootRange.lowerBound, root + step))
    }
}

// MARK: - The menu bar (design §4.7)

/// One command of the iPad menu bar and the ⌘ overlay. `title` is the key in `Tablet.strings`.
public struct TabletShortcut: Equatable, Sendable, Identifiable {
    /// 66: `chords` (number keys 1–7 write the key's chords, as Hookpad's degree keys; December 2026 report).
    public enum Menu: String, CaseIterable, Sendable { case file, edit, song, chords, track, transport, view, room, help }

    public enum Key: Hashable, Sendable {
        case character(Character)
        case space, returnKey, delete, leftArrow, rightArrow
    }

    public enum Modifier: String, Hashable, Sendable, CaseIterable { case command, shift, option, control }

    public enum Action: String, CaseIterable, Sendable {
        case newSong, newWindow, projects, anySong, export, savesOnItsOwn
        case undo, redo, repeatLast, copyBars, pasteBars, duplicate, deleteClip
        case commands, tempo, mastering
        case degree1, degree2, degree3, degree4, degree5, degree6, degree7
        case muteSelected, soloSelected, trackSound
        case playStop, drumTake, loop, backToStart, barBack, barForward
        case grid, jam, mixer, sidebar, inspector, keyboard, zoomIn, zoomOut, focusSection
        case roomPanel, karaoke, practice
        case help

        /// 66: the scale degree (1–7) a number key writes, nil for every other command.
        public var degree: Int? {
            switch self {
            case .degree1: 1
            case .degree2: 2
            case .degree3: 3
            case .degree4: 4
            case .degree5: 5
            case .degree6: 6
            case .degree7: 7
            default: nil
            }
        }

        /// The number key's command for a degree (1–7).
        public static func degree(_ degree: Int) -> Action? { allCases.first { $0.degree == degree } }

        /// 84: the commands that go on while their key is held: change after change, a bar or a zoom step at a time. All
        /// others run once per press. iPadOS repeats a held key's command unless told not to, and a key counts as held while
        /// the app is busy: one ⌘I opened the inspector and closed it again.
        public var repeatsWhileHeld: Bool {
            switch self {
            case .undo, .redo, .barBack, .barForward, .zoomIn, .zoomOut: true
            default: false
            }
        }
    }

    public let action: Action
    public let menu: Menu
    public let title: String
    public let key: Key
    public let modifiers: Set<Modifier>

    public var id: Action { action }

    public init(_ action: Action, _ menu: Menu, _ title: String, _ key: Key, _ modifiers: Set<Modifier> = []) {
        self.action = action
        self.menu = menu
        self.title = title
        self.key = key
        self.modifiers = modifiers
    }

    /// A key without ⌘, ⌥ or ⌃ (Space, R, ←…). Text fields keep such keys while they edit; the studio's own
    /// commands are off while a sheet is open, as the iPhone's hidden key commands are.
    public var isPlain: Bool { modifiers.isDisjoint(with: [.command, .option, .control]) }

    /// A plain key that musical typing plays: off while "Play from the keyboard" is on, so the note sounds.
    public var yieldsToMusicalTyping: Bool {
        guard isPlain, case .character(let character) = key, let lower = character.lowercased().first else { return false }
        return MusicalTyping.keys.contains(lower)
    }

    /// The pair the system matches (two commands must never share one).
    public struct Chord: Hashable, Sendable {
        public let key: Key
        public let modifiers: Set<Modifier>
        public init(_ key: Key, _ modifiers: Set<Modifier> = []) { self.key = key; self.modifiers = modifiers }
    }

    public var chord: Chord { Chord(key, modifiers) }
}

public enum TabletShortcuts {
    /// Design §4.7, in menu order. Copy and Paste bars take ⌥⌘C and ⌥⌘V: ⌘C and ⌘V stay the system's Copy and
    /// Paste for text. ⌘S is not "Save": the song saves on its own, and ⌘S says so. The keyboard dock is ⇧⌘K.
    /// 66: ⌥⌘N opens the song in a window of its own (the standard New Window key), ⌃⌘S shows or hides the songs and
    /// parts sidebar (the standard sidebar key), and the plain number keys 1–7 write the key's chord on that degree.
    public static let all: [TabletShortcut] = [
        .init(.newSong, .file, "New song", .character("n"), [.command]),
        .init(.newWindow, .file, "Open in a new window", .character("n"), [.command, .option]),
        .init(.projects, .file, "Projects", .character("o"), [.command]),
        .init(.anySong, .file, "Any song (stems)", .character("o"), [.command, .shift]),
        .init(.export, .file, "Export…", .character("e"), [.command]),
        .init(.savesOnItsOwn, .file, "Saves on its own", .character("s"), [.command]),
        .init(.undo, .edit, "Undo the last change", .character("z"), [.command]),
        .init(.redo, .edit, "Redo", .character("z"), [.command, .shift]),
        .init(.repeatLast, .edit, "Repeat the last action", .character("y"), [.command]),
        .init(.copyBars, .edit, "Copy bars", .character("c"), [.command, .option]),
        .init(.pasteBars, .edit, "Paste bars", .character("v"), [.command, .option]),
        .init(.duplicate, .edit, "Duplicate", .character("d"), [.command]),
        .init(.deleteClip, .edit, "Delete clip", .delete),
        .init(.commands, .song, "Commands…", .character("k"), [.command]),
        .init(.tempo, .song, "Tempo…", .character("t"), [.command]),
        .init(.mastering, .song, "Mastering…", .character("m"), [.command, .option]),
        .init(.degree1, .chords, "Chord on I", .character("1")),
        .init(.degree2, .chords, "Chord on II", .character("2")),
        .init(.degree3, .chords, "Chord on III", .character("3")),
        .init(.degree4, .chords, "Chord on IV", .character("4")),
        .init(.degree5, .chords, "Chord on V", .character("5")),
        .init(.degree6, .chords, "Chord on VI", .character("6")),
        .init(.degree7, .chords, "Chord on VII", .character("7")),
        .init(.muteSelected, .track, "Mute selected", .character("m")),
        .init(.soloSelected, .track, "Solo selected", .character("s")),
        .init(.trackSound, .track, "Track sound…", .character("s"), [.command, .option]),
        .init(.playStop, .transport, "Play or stop", .space),
        .init(.drumTake, .transport, "Start a drum take", .character("r")),
        .init(.loop, .transport, "Loop on or off", .character("l")),
        .init(.backToStart, .transport, "Back to start", .returnKey),
        .init(.barBack, .transport, "Bar back", .leftArrow),
        .init(.barForward, .transport, "Bar forward", .rightArrow),
        .init(.grid, .view, "Grid", .character("1"), [.command]),
        .init(.jam, .view, "Jam", .character("2"), [.command]),
        .init(.mixer, .view, "Mixer", .character("3"), [.command]),
        .init(.sidebar, .view, "Songs and parts", .character("s"), [.command, .control]),
        .init(.inspector, .view, "Inspector", .character("i"), [.command]),
        .init(.keyboard, .view, "Keyboard", .character("k"), [.command, .shift]),
        .init(.zoomIn, .view, "Zoom in", .character("+"), [.command]),
        .init(.zoomOut, .view, "Zoom out", .character("-"), [.command]),
        .init(.focusSection, .view, "Focus the section", .character("f")),
        .init(.roomPanel, .room, "Room panel", .character("j"), [.command]),
        .init(.karaoke, .room, "Karaoke", .character("k"), [.command, .option]),
        .init(.practice, .room, "Practice", .character("p"), [.command, .option]),
        .init(.help, .help, "How it all works", .character("?"), [.command]),
    ]

    public static func shortcut(_ action: TabletShortcut.Action) -> TabletShortcut {
        all.first { $0.action == action } ?? all[0]
    }

    public static func menu(_ menu: TabletShortcut.Menu) -> [TabletShortcut] { all.filter { $0.menu == menu } }

    /// The iPhone's hidden key commands (`StudioKeyCommands` in StudioView) and the header's ⌘K. They stay on every
    /// iPhone and are turned off on iPad, where the menu bar has these commands instead.
    public static let phoneHidden: [TabletShortcut.Chord] = [
        .init(.space), .init(.character("r")), .init(.character("l")), .init(.character("f")),
        .init(.character("z"), [.command]), .init(.character("z"), [.command, .shift]), .init(.character("y"), [.command]),
        .init(.character("1"), [.command]), .init(.character("2"), [.command]), .init(.character("3"), [.command]),
        .init(.character("k"), [.command]),
    ]
}
