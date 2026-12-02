import Foundation

// MARK: - 61 · The iPad layout decision (BUILD61_ARCHITECT §A4.1, §A4.2; group I owns this file)
//
// `StudioView.body` switches once on `TabletLayout.decide`: every iPhone (Pro Max in landscape included, 932–956 pt
// wide) and every iPad window narrower than 700 pt get `.phone`, which renders today's view tree unchanged. iPad
// windows from 700 pt get the tablet shell: regular up to 1,099 pt, wide from 1,100. The inspector is a column from
// 1,000 pt and a sheet below. The idiom guard is what keeps iPhones out: a width-only rule would change them.
//
// Step 0 holds the decision (pure and shared with the app); group I adds `GridMetrics` and the panel rules.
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
