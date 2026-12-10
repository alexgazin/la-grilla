import Foundation

/// A frozen pinch reference in musical bars and viewport points. UI scroll
/// callbacks may arrive after a width change; they must not move this anchor.
public struct TimelineZoom: Sendable {
    /// The narrowest bar of the classic Grid. 65: a long song zooms out further, until it fits
    /// the width (`minimumWidth(viewportWidth:barCount:)`).
    public static let minimumBarWidth: Double = 68
    public static let maximumBarWidth: Double = 640
    /// 65: never narrower than this, whatever the song (64 bars on the narrowest iPhone are ~4.7 pt).
    public static let overviewFloor: Double = 1

    public struct Position: Equatable, Sendable {
        public let barWidth: Double
        public let offset: Double
        /// 65: the Grid also waits for a part opened from the whole-song map to lay out before it scrolls there.
        public init(barWidth: Double, offset: Double) { self.barWidth = barWidth; self.offset = offset }
    }

    public let initialBarWidth: Double
    public let anchorBars: Double
    public let anchorX: Double
    public let viewportWidth: Double
    public let barCount: Int
    /// 65: how far this pinch can zoom out: down to the whole song across the viewport.
    public let minimumWidth: Double

    public init?(barWidth: Double, offset: Double, viewportWidth: Double,
                 anchorX: Double, barCount: Int) {
        guard barWidth.isFinite, offset.isFinite, viewportWidth.isFinite,
              anchorX.isFinite, barWidth > 0, viewportWidth > 0,
              (1...64).contains(barCount) else { return nil }
        minimumWidth = Self.minimumWidth(viewportWidth: viewportWidth, barCount: barCount)
        initialBarWidth = min(Self.maximumBarWidth, max(minimumWidth, barWidth))
        self.viewportWidth = viewportWidth
        self.barCount = barCount
        self.anchorX = min(viewportWidth, max(0, anchorX))
        let initialOffset = min(max(0, Double(barCount) * initialBarWidth - viewportWidth), max(0, offset))
        anchorBars = (initialOffset + self.anchorX) / initialBarWidth
    }

    /// The classic bounds (68…640 pt): default widths and anything that is not a zoom-out to the whole song.
    public static func clampedWidth(_ width: Double) -> Double {
        min(maximumBarWidth, max(minimumBarWidth, width))
    }

    /// 65 · The bar width that shows all `barCount` bars across `viewportWidth` (Andrey's build-64 note:
    /// a 44-bar arrangement could not be zoomed out far enough to see its structure as a map). Rounded
    /// down to a quarter point, so the bars never come out a hair wider than the view and scroll.
    public static func fitWidth(viewportWidth: Double, barCount: Int) -> Double {
        guard viewportWidth.isFinite, viewportWidth > 0, barCount > 0 else { return minimumBarWidth }
        return min(maximumBarWidth, max(overviewFloor, (viewportWidth / Double(barCount) * 4).rounded(.down) / 4))
    }

    /// 65 · The narrowest bar for this song and view: 68 pt, or narrower when that is what it takes
    /// to see the whole song at once.
    public static func minimumWidth(viewportWidth: Double, barCount: Int) -> Double {
        min(minimumBarWidth, fitWidth(viewportWidth: viewportWidth, barCount: barCount))
    }

    /// 65 · `clampedWidth` that lets a long song zoom out until it fits `viewportWidth`.
    public static func clampedWidth(_ width: Double, viewportWidth: Double, barCount: Int) -> Double {
        min(maximumBarWidth, max(minimumWidth(viewportWidth: viewportWidth, barCount: barCount), width))
    }

    public func position(magnification: Double) -> Position? {
        guard magnification.isFinite, magnification > 0 else { return nil }
        let width = min(Self.maximumBarWidth, max(minimumWidth, initialBarWidth * magnification))
        let maximumOffset = max(0, Double(barCount) * width - viewportWidth)
        return Position(barWidth: width,
                        offset: min(maximumOffset, max(0, anchorBars * width - anchorX)))
    }
}
