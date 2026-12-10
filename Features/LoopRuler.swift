import SwiftUI
import UIKit
import MusicDomain

/// 66 · The loop on the Grid's ruler (guidelines report, «Транспорт, луп и плейхед»; Logic for iPad's cycle area,
/// GarageBand's ruler): a drag along the bar numbers draws a loop and turns it on; a drag from an edge of the loop
/// moves that edge, from its middle the whole loop (`LoopRulerDrag`). A tap still picks the bar under it (the bar
/// numbers' own action, now delivered from here). A vertical drag, or a drag while the loop cannot change, is left
/// to the scroll views. VoiceOver keeps the bar numbers as the elements; the loop button's menu and the bar
/// selection's "Loop these bars" do the same as the drag.
struct LoopRulerControl: UIViewRepresentable {
    let barWidth: CGFloat
    let songBars: Int
    /// The loop the ruler shows (song bars from 0), on or kept while off; nil when there is none to adjust.
    let region: Range<Int>?
    /// The loop can change now (no take, Perform or locked edit owns it).
    let editable: Bool
    let tapBar: (Int) -> Void
    /// The loop while a finger draws it; nil once the drag ends or is cancelled.
    let draft: (Range<Int>?) -> Void
    let commit: (Range<Int>) -> Void

    func makeUIView(context: Context) -> LoopRulerView { LoopRulerView(frame: .zero) }
    func updateUIView(_ view: LoopRulerView, context: Context) {
        view.barWidth = barWidth; view.songBars = songBars; view.region = region; view.editable = editable
        view.tapBar = tapBar; view.draft = draft; view.commit = commit
    }
}

final class LoopRulerView: UIView, UIGestureRecognizerDelegate {
    var barWidth: CGFloat = 96
    var songBars = 1
    var region: Range<Int>?
    var editable = true
    var tapBar: ((Int) -> Void)?
    var draft: ((Range<Int>?) -> Void)?
    var commit: ((Range<Int>) -> Void)?
    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private var grip: LoopRulerDrag.Grip?
    private var startRegion: Range<Int>?
    private var current: Range<Int>?

    override init(frame: CGRect) { super.init(frame: frame); configure() }
    required init?(coder: NSCoder) { super.init(coder: coder); configure() }

    private func configure() {
        backgroundColor = .clear; isOpaque = false
        // The bar numbers under this view stay the accessibility elements.
        isAccessibilityElement = false; accessibilityElementsHidden = true
        pan.maximumNumberOfTouches = 1; pan.delegate = self
        pan.addTarget(self, action: #selector(panned(_:))); addGestureRecognizer(pan)
        tap.delegate = self; tap.addTarget(self, action: #selector(tapped(_:))); tap.require(toFail: pan); addGestureRecognizer(tap)
    }

    /// Bars from the song's start under a point.
    private func bars(_ point: CGPoint) -> Double { Double(point.x / max(1, barWidth)) }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        tapBar?(max(0, Int(bars(recognizer.location(in: self)).rounded(.down))))
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let x = bars(recognizer.location(in: self))
        switch recognizer.state {
        case .began:
            // The grip is where the finger went down, not where the pan was recognised.
            let down = x - Double(recognizer.translation(in: self).x / max(1, barWidth))
            startRegion = region
            grip = LoopRulerDrag.grip(at: down, region: region, barWidth: Double(barWidth), songBars: songBars)
            current = nil
            update(x)
        case .changed:
            update(x)
        case .ended:
            update(x)
            if let current { commit?(current) }
            finish()
        default:
            finish()
        }
    }

    private func update(_ x: Double) {
        guard let grip else { return }
        let next = LoopRulerDrag.region(for: grip, from: startRegion, to: x, songBars: songBars)
        guard next != current else { return }
        // A detent each time the loop takes or gives a bar.
        if current != nil { Luz.Haptics.selection() }
        current = next
        draft?(next)
    }

    private func finish() {
        let drawing = grip != nil
        grip = nil; startRegion = nil; current = nil
        if drawing { draft?(nil) }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan else { return true }
        guard editable, songBars > 0 else { return false }
        let velocity = pan.velocity(in: window)
        return abs(velocity.x) > abs(velocity.y)
    }

    /// The scroll views wait to see whether the finger draws a loop (it fails at once on a vertical drag).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === pan && other.view is UIScrollView && other is UIPanGestureRecognizer
    }
}
