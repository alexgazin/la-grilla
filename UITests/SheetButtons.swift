import XCTest

/// 66 · HIG Sheets (App/SheetActions.swift, DESIGN_SYSTEM_RU §7): a sheet with nothing to confirm has one Close (the
/// xmark, leading) named "<sheet>.close"; an editing sheet has Cancel (leading) and Done (trailing), named
/// "<sheet>.cancel" and "<sheet>.done". Tests reach them by these identifiers, never by a label, in either language.
extension XCUIApplication {
    /// A sheet's Close ("settings" → "settings.close").
    @MainActor func sheetClose(_ sheet: String) -> XCUIElement { buttons[sheet + ".close"] }
    /// An editing sheet's Done: keeps the changes.
    @MainActor func sheetDone(_ sheet: String) -> XCUIElement { buttons[sheet + ".done"] }
    /// An editing sheet's Cancel: the song goes back to how the sheet found it.
    @MainActor func sheetCancel(_ sheet: String) -> XCUIElement { buttons[sheet + ".cancel"] }
}
