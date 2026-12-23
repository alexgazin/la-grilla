import Testing
import Foundation
@testable import MusicDomain

/// 61 · I: the iPad layout (BUILD61_ARCHITECT §A4, §B3; design §4). Every iPhone keeps the iPhone tree, the Grid's
/// phone metrics are today's constants, and the tablet numbers are the design's.
struct TabletLayoutTests {
    // MARK: The decision

    /// Every iPhone the app runs on (iOS 26: SE 2/3, 11 to 17, Pro and Pro Max, Air), both orientations.
    static let phones: [(Double, Double)] = [
        (375, 667), (414, 896), (390, 844), (393, 852), (402, 874), (420, 912), (428, 926), (430, 932), (440, 956)
    ]

    @Test func everyIPhoneSizeAndOrientationIsThePhone() {
        for (width, height) in Self.phones {
            #expect(TabletLayout.decide(idiom: .phone, width: width, height: height) == .phone, "portrait \(width)")
            #expect(TabletLayout.decide(idiom: .phone, width: height, height: width) == .phone, "landscape \(height)")
        }
        // A width-only rule would turn a Pro Max in landscape into a tablet; the idiom guard keeps it a phone.
        #expect(TabletLayout.decide(idiom: .phone, width: 1_400, height: 1_000) == .phone)
        #expect(TabletLayout.decide(idiom: .other, width: 1_400, height: 1_000) == .phone)
        #expect(TabletLayout.decide(idiom: .pad, width: .nan, height: 800) == .phone)
    }

    @Test func iPadWindowWidthsPickTheClass() {
        #expect(TabletLayout.decide(idiom: .pad, width: 699, height: 1_000) == .phone)
        #expect(TabletLayout.decide(idiom: .pad, width: 700, height: 1_000) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 999, height: 1_000) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_000, height: 800) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_099, height: 800) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_100, height: 800) == .wide)
        // 11″ and 13″ in both orientations, and a narrow Stage Manager window.
        #expect(TabletLayout.decide(idiom: .pad, width: 834, height: 1_194) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_194, height: 834) == .wide)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_032, height: 1_376) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1_376, height: 1_032) == .wide)
        #expect(TabletLayout.decide(idiom: .pad, width: 507, height: 1_032) == .phone)
    }

    @Test func theInspectorIsAColumnFrom1000Points() {
        #expect(!TabletLayout.inspectorIsColumn(layout: .regular, width: 999))
        #expect(TabletLayout.inspectorIsColumn(layout: .regular, width: 1_000))
        #expect(TabletLayout.inspectorIsColumn(layout: .regular, width: 1_099))
        #expect(TabletLayout.inspectorIsColumn(layout: .wide, width: 1_100))
        #expect(!TabletLayout.inspectorIsColumn(layout: .phone, width: 1_400))
        #expect(TabletLayout.regular.inspectorWidth == 360 && TabletLayout.wide.inspectorWidth == 400)
        #expect(!TabletLayout.phone.isTablet && TabletLayout.regular.isTablet && TabletLayout.wide.isTablet)
    }

    @Test func theConsoleAndTheKeyboardDock() {
        #expect(TabletLayout.consoleMaxWidth == 720)
        #expect(TabletLayout.wide.consoleRows == 1 && TabletLayout.regular.consoleRows == 2)
        #expect(TabletLayout.regular.keyboardOctaves == 3 && TabletLayout.wide.keyboardOctaves == 4)
    }

    // MARK: Grid

    @Test func gridPhoneMetricsAreTodaysConstants() {
        let phone = GridMetrics.metrics(for: .phone)
        #expect(phone == .phone)
        #expect(phone.barsAcross == 4 && phone.labelColumn == 72 && phone.labelColumnLandscape == 96)
        #expect(phone.harmonyLane == 132 && phone.drumLane == 100 && phone.bassLane == 92 && phone.melodyLane == 64)
        #expect(phone.minimumBarWidth == nil && phone.compactsInLandscape && phone.scalesLanesWithHeight)
        // GridView's former `(width - gutter) / min(4, max(1, bars))`, bit for bit.
        for (width, height) in Self.phones + Self.phones.map({ ($0.1, $0.0) }) {
            let gutter = width > height ? 96.0 : 72.0
            #expect(phone.labelColumn(width: width, height: height) == gutter)
            for bars in [0, 1, 2, 3, 4, 8, 64, 256] {
                let old = (width - gutter) / Double(min(4, max(1, bars)))
                #expect(phone.fittedBarWidth(viewportWidth: width, labelColumn: gutter, songBars: bars) == old)
            }
        }
    }

    /// 84 · The chords, the drums and the bass are seen whole at rest: under the chips and the ruler, above the row of tools.
    @Test func gridPhoneLanesEndAboveTheTools() {
        let phone = GridMetrics.phone, lanes = phone.harmonyLane + phone.drumLane + phone.bassLane
        for height in [490.0, 568, 620] {
            let scale = phone.laneScale(viewportHeight: height)
            #expect(abs(GridMetrics.aboveLanes + lanes * scale + GridMetrics.toolsRow - height) < 0.01, "\(height) pt")
        }
        // The smallest and the largest lane stay usable; a short screen scrolls.
        #expect(phone.laneScale(viewportHeight: 400) == 0.78 && phone.laneScale(viewportHeight: 900) == 1.35)
        #expect(GridMetrics.regular.laneScale(viewportHeight: 568) == 1 && GridMetrics.wide.laneScale(viewportHeight: 568) == 1)
    }

    @Test func gridTabletMetricsFollowTheDesign() {
        let regular = GridMetrics.metrics(for: .regular), wide = GridMetrics.metrics(for: .wide)
        #expect(regular.barsAcross == 8 && regular.labelColumn == 132 && regular.labelColumnLandscape == 132)
        #expect(regular.harmonyLane == 132 && regular.drumLane == 100 && regular.melodyLane == 72)
        #expect(wide.barsAcross == 16 && wide.labelColumn == 148 && wide.labelColumnLandscape == 148)
        #expect(wide.harmonyLane == 120 && wide.drumLane == 92 && wide.melodyLane == 64)
        for metrics in [regular, wide] {
            #expect(metrics.minimumBarWidth == 72 && !metrics.compactsInLandscape && !metrics.scalesLanesWithHeight)
        }
        // 11″ portrait: 8 bars across the 702 pt timeline; 13″ landscape: 16 bars, each at least 72 pt.
        #expect(regular.fittedBarWidth(viewportWidth: 834, labelColumn: 132, songBars: 32) == (834.0 - 132) / 8)
        #expect(wide.fittedBarWidth(viewportWidth: 1_376, labelColumn: 148, songBars: 32) == (1_376.0 - 148) / 16)
        // With the inspector open the canvas narrows: bars stay 72 and the timeline scrolls.
        #expect(wide.fittedBarWidth(viewportWidth: 976, labelColumn: 148, songBars: 32) == 72)
        // A short song fills the width.
        #expect(wide.fittedBarWidth(viewportWidth: 1_376, labelColumn: 148, songBars: 4) == (1_376.0 - 148) / 4)
        #expect(TimelineZoom.clampedWidth(wide.fittedBarWidth(viewportWidth: 976, labelColumn: 148, songBars: 32)) == 72)
    }

    // MARK: Mixer

    @Test func mixerStripsFitEveryChannelOnTheTablet() {
        func strips(_ layout: TabletLayout, _ width: Double, _ tracks: Int = 8) -> [Double] {
            let value = TabletLayout.mixerStrips(layout: layout, canvasWidth: width, tracks: tracks)
            return [value.strip, value.master]
        }
        #expect(strips(.wide, 1_376) == [120, 108], "13″ landscape: 8 × 120 + 108 = 1,068")
        #expect(strips(.regular, 1_032) == [104, 108], "13″ portrait: 8 × 104 + 108 = 940")
        #expect(strips(.wide, 1_194) == [120, 108], "11″ landscape: 1,068 of 1,194")
        #expect(strips(.regular, 834) == [88, 100], "11″ portrait: 8 × 88 + 100 = 804")
        #expect(strips(.regular, 834, 4) == [120, 108], "fewer tracks keep the full strips")
        #expect(strips(.regular, 700) == [88, 100], "too narrow for all: 88 and the strips scroll")
        for width in [375.0, 440, 956] { #expect(strips(.phone, width) == [120, 108], "the iPhone keeps 120 and 108") }
        for (layout, width) in [(TabletLayout.wide, 1_376.0), (.regular, 1_032), (.wide, 1_194), (.regular, 834)] {
            let value = strips(layout, width)
            #expect(8 * value[0] + value[1] <= width - 2 * TabletLayout.mixerTabletMargin, "no horizontal scroll at \(width)")
        }
        #expect(TabletLayout.fineFaderScale == 0.1)
    }

    // MARK: Jam

    @Test func jamPadsStayUnderTheThumb() {
        #expect(TabletLayout.jamPadSide(layout: .phone, canvasWidth: 440) == nil, "the iPhone keeps its own pads")
        #expect(TabletLayout.jamPadSide(layout: .regular, canvasWidth: 834) == 120)
        #expect(TabletLayout.jamPadSide(layout: .regular, canvasWidth: 1_032) == 132)
        for width in [1_100.0, 1_180, 1_194, 1_366, 1_376, 2_000] {
            let side = TabletLayout.jamPadSide(layout: .wide, canvasWidth: width) ?? 0
            #expect(TabletLayout.jamPadRange.contains(side), "wide pads at \(width): \(side)")
        }
        #expect(TabletLayout.jamPadSide(layout: .wide, canvasWidth: 1_376) == 132)
        #expect(TabletLayout.jamPadGridWidth(side: 120) == 504 && TabletLayout.jamPadGap == 8)
        #expect(TabletLayout.wide.jamTwoColumns && !TabletLayout.regular.jamTwoColumns && !TabletLayout.phone.jamTwoColumns)
    }

    // MARK: Musical typing

    @Test func theQwertyRowPlaysAPiano() {
        #expect(MusicalTyping.pitch(for: "a", root: 60) == 60)
        #expect(MusicalTyping.pitch(for: "w", root: 60) == 61)
        #expect(MusicalTyping.pitch(for: "S", root: 60) == 62, "Caps Lock or Shift play the same note")
        #expect(MusicalTyping.pitch(for: "j", root: 60) == 71)
        #expect(MusicalTyping.pitch(for: "k", root: 60) == 72)
        let whites = "asdfghjk".compactMap { MusicalTyping.pitch(for: String($0), root: 48) }
        #expect(whites == [48, 50, 52, 53, 55, 57, 59, 60], "A–K are the white keys from C")
        let blacks = "wetyu".compactMap { MusicalTyping.pitch(for: String($0), root: 48) }
        #expect(blacks == [49, 51, 54, 56, 58], "W E T Y U are the black keys")
        for other in ["r", "l", " ", "1", "ab", "", "z", "x"] { #expect(MusicalTyping.pitch(for: other, root: 60) == nil, "\(other)") }
        #expect(MusicalTyping.pitch(for: "k", root: 120) == nil, "never above MIDI 127")
        #expect(MusicalTyping.root(after: "z", from: 60) == 48 && MusicalTyping.root(after: "X", from: 60) == 72)
        #expect(MusicalTyping.root(after: "z", from: 24) == 24 && MusicalTyping.root(after: "x", from: 96) == 96)
        #expect(MusicalTyping.root(after: "a", from: 60) == nil)
    }

    // MARK: The menu bar

    @Test func noTwoCommandsShareAKey() {
        let chords = TabletShortcuts.all.map(\.chord)
        #expect(Set(chords).count == chords.count, "every command has its own key")
        #expect(Set(TabletShortcuts.all.map(\.action)) == Set(TabletShortcut.Action.allCases), "every action is in the menus once")
        #expect(TabletShortcuts.all.count == TabletShortcut.Action.allCases.count)
        for menu in TabletShortcut.Menu.allCases { #expect(!TabletShortcuts.menu(menu).isEmpty, "\(menu) has commands") }
    }

    @Test func commandsLeaveTheSystemKeysAlone() {
        // Text editing and the system keep ⌘C ⌘V ⌘X ⌘A, ⌘W ⌘Q ⌘H and ⌘Tab.
        let letters: [Character] = ["c", "v", "x", "a", "w", "q", "h"]
        let system = letters.map { letter in TabletShortcut.Chord(.character(letter), [.command]) }
        for chord in system { #expect(!TabletShortcuts.all.contains { $0.chord == chord }, "\(chord) stays the system's") }
        #expect(TabletShortcuts.shortcut(.copyBars).modifiers == [.command, .option])
        #expect(TabletShortcuts.shortcut(.pasteBars).modifiers == [.command, .option])
    }

    @Test func theMenuBarHasEveryHiddenIPhoneCommand() {
        // On iPad the hidden buttons are off, so nothing the iPhone's keyboard does may go missing.
        let chords = Set(TabletShortcuts.all.map(\.chord))
        for chord in TabletShortcuts.phoneHidden { #expect(chords.contains(chord), "\(chord) is in the menu bar") }
    }

    @Test func musicalTypingTakesOnlyItsOwnLetters() {
        let yielding = Set(TabletShortcuts.all.filter(\.yieldsToMusicalTyping).map(\.action))
        #expect(yielding == [.soloSelected, .focusSection], "S and F are notes while the keyboard plays")
        for shortcut in TabletShortcuts.all where !shortcut.isPlain { #expect(!shortcut.yieldsToMusicalTyping) }
        #expect(TabletShortcuts.shortcut(.playStop).isPlain && !TabletShortcuts.shortcut(.playStop).yieldsToMusicalTyping)
        #expect(TabletShortcuts.shortcut(.drumTake).isPlain && !TabletShortcuts.shortcut(.drumTake).yieldsToMusicalTyping, "R records")
        #expect(!TabletShortcuts.shortcut(.redo).isPlain, "⇧ alone does not make a command plain-typed text")
    }

    @Test func everyMenuTitleIsInTheTabletTable() throws {
        for language in ["en", "ru"] {
            let table = try Build61ContractTests.table("Tablet", language)
            for title in Set(TabletShortcuts.all.map(\.title)) { #expect(table[title] != nil, "\(language): “\(title)” is in Tablet.strings") }
            for menu in ["File", "Edit", "Song", "Track", "Transport", "View", "Room", "Help", "Play from the keyboard", "Close the panel"] {
                #expect(table[menu] != nil, "\(language): “\(menu)”")
            }
        }
    }
}
