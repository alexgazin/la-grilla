import SwiftUI
import UIKit
import MusicDomain

/// U70 · What's new in this build, once after an update, each with a Try button.
struct WhatsNewView: View {
    @Bindable var session: Session
    /// 58: the build's own art once it is in the catalog; until then the previous build's plate.
    private var art: String { ["whatsnew-61", "whatsnew-60", "whatsnew-59", "whatsnew-58"].first { name in ArtPlate.exists(name) } ?? "whatsnew-57" }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // 58: the cover runs edge to edge under the glass toolbar (the app's one background extension).
                    ArtPlate(asset: art, height: 220, hero: true)
                    items.padding(20)
                }
            }
            .background(Color.ink)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil }.accessibilityIdentifier("whatsnew.done") } }
        }.tint(.mint)
    }

    /// 61 · A row's text from its feature table (Localizable.strings is frozen since 60). "50%" is stored as "50%%".
    static func text(_ key: String, table: String?) -> String {
        guard let table else { return NSLocalizedString(key, comment: "What's New") }
        let stored = key.replacingOccurrences(of: "%", with: "%%")
        let found = NSLocalizedString(stored, tableName: table, comment: "What's New")
        return found.replacingOccurrences(of: "%%", with: "%")
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New in La Grilla").font(StudioTypography.display)
            ForEach(Array(WhatsNew.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.symbol).font(.title3).foregroundStyle(Color.mint).frame(width: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: Self.text(item.title, table: item.table)).font(.headline)
                        Text(verbatim: Self.text(item.detail, table: item.table)).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        if let command = item.command {
                            Button("Try it") { session.sheet = nil; session.run(command) }.font(.callout.weight(.semibold)).frame(minHeight: 44)
                                .accessibilityIdentifier("whatsnew.try.\(index)")
                        }
                    }
                }
            }
        }
    }
}
