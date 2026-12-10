import SwiftUI
import MusicDomain

// MARK: - 66 · Sheet buttons (HIG Sheets, button placement as of March 2026; December 2026 guidelines report)
//
// A sheet with nothing to confirm (information, a list, a tool whose results are applied by its own Keep, Apply or
// Save) has one Close on the leading side: the system close role with the standard xmark, never the word "Close".
// A sheet whose controls edit the song has Cancel on the leading side and Done on the trailing side: each change
// applies as it is made, Done keeps them, Cancel takes the song back to how it stood when the sheet opened, in one
// Undo step. A Done is never alone, and Cancel, Done and Back never show together (a pushed screen has Back only).
// Every button carries "<sheet>.close", "<sheet>.cancel" or "<sheet>.done", so UI tests never tap a label.

/// The leading Close of a sheet: the system close role and the xmark, read by VoiceOver as "Close". `id` is the
/// accessibility identifier ("help.close"), never shown.
struct SheetCloseButton: View {
    let identifier: String
    let action: () -> Void

    init(id identifier: String, action: @escaping () -> Void) {
        self.identifier = identifier
        self.action = action
    }

    var body: some View {
        Button(role: .close, action: action) { Label("Close", systemImage: "xmark") }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier(identifier)
    }
}

/// An editing sheet's Cancel (leading) and Done (trailing), named "<prefix>.cancel" and "<prefix>.done". `opened`
/// is the song as it stood when the sheet appeared (the sheet keeps it in its own state). `finish` runs before
/// either button closes the sheet (stop a preview, a request, a learn mode). In a room the sheet has one Close
/// ("<prefix>.close") instead: every edit there is already shared, and Undo takes back your own.
struct SheetEditButtons: ToolbarContent {
    let session: Session
    let opened: Project?
    let prefix: String
    var finish: () -> Void = {}
    let close: () -> Void

    /// In a room every edit is shared as it is made.
    private var shared: Bool { session.roomObserver != nil }

    @ToolbarContentBuilder var body: some ToolbarContent {
        if !shared {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    finish()
                    if let opened { session.cancelSheetEdits(since: opened) }
                    close()
                }
                .accessibilityIdentifier(prefix + ".cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { finish(); close() }.accessibilityIdentifier(prefix + ".done")
            }
        }
        if shared {
            ToolbarItem(placement: .cancellationAction) {
                SheetCloseButton(id: prefix + ".close") { finish(); close() }
            }
        }
    }
}

extension View {
    /// Keeps the song as it stood when this editing sheet appeared, for its Cancel (`SheetEditButtons`).
    func rememberingOpenedSong(_ session: Session, in opened: Binding<Project?>) -> some View {
        onAppear { if opened.wrappedValue == nil { opened.wrappedValue = session.project } }
    }
}
