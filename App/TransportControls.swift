import SwiftUI
import UIKit
import MusicDomain

// 66 · The transport's behaviour from the December 2026 guidelines report («Транспорт, луп и плейхед», «Жесты и
// хаптика»): the loop switch with its menu, Undo in the transport capsule, the system's Undo gestures and
// «К плейхеду». The rules are in MusicDomain (TransportGuidelines.swift); these views draw them.

/// 66 · The transport's strings (Localizable.strings is frozen; feature tables since build 60).
enum TransportText {
    static func string(_ key: String) -> String { NSLocalizedString(key, tableName: "Transport", comment: "Transport") }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(string(key)) }
}

/// 66 · Settings › Transport.
enum TransportPreferences {
    /// The bars follow the playhead while the song plays (on by default); off, they stay where the musician put them.
    static let followKey = "transport.followPlayhead"
}

// MARK: - The loop switch

/// 66 · The loop switch (Logic's cycle button). A tap turns the loop on or off: off keeps its bars, so on brings
/// them back (a loop drawn on the ruler comes back where it was drawn). Touch and hold: loop this part, skip the
/// loop, play on, remove the loop. VoiceOver has the same as actions.
///
/// 84: a button with a context menu, like Export in the header. It was a `Menu` with a `primaryAction`, and iOS 26 does
/// not run a menu's primary action on a tap (Apple's forum, thread 798853; touch and hold did open the menu), so this
/// switch and the transport's Undo did not answer a tap.
struct TransportLoopButton: View {
    @Bindable var session: Session

    @ViewBuilder private var menu: some View {
        Button(TransportText.string("Loop this part"), systemImage: "repeat") { session.loopSelectedPart() }
            .accessibilityIdentifier("transport.loop.part")
        if session.loop {
            Button(TransportText.string("Skip loop"), systemImage: "forward.end") { session.skipLoop() }
                .accessibilityIdentifier("transport.loop.skip")
            Button(TransportText.string("Play on"), systemImage: "arrow.right") { session.releaseLoop() }
                .accessibilityIdentifier("transport.loop.release")
        }
        if session.loop || session.keepsLoopRegion {
            Button(TransportText.string("Remove loop"), systemImage: "xmark", role: .destructive) { session.removeLoop() }
                .accessibilityIdentifier("transport.loop.remove")
        }
    }

    var body: some View {
        Button { session.toggleLoop() } label: {
            Image(systemName: "repeat")
                .font(StudioTypography.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(session.loop ? Color.loop : Color.secondary)
                .frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .background { if session.loop { Circle().fill(Color.loop.opacity(0.12)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.hitTarget / 2, plate: false))
        .contentShape(.contextMenuPreview, Circle())
        .contextMenu { menu }
        .accessibilityLabel(Text("Toggle loop"))
        .accessibilityValue(Text(LocalizedStringKey(session.loop ? "On" : "Off")))
        .accessibilityHint(Text(TransportText.string("Touch and hold for Skip loop, Play on and Remove loop.")))
        .accessibilityActions {
            Button(TransportText.string("Loop this part")) { session.loopSelectedPart() }
            if session.loop { Button(TransportText.string("Skip loop")) { session.skipLoop() } }
            if session.loop || session.keepsLoopRegion { Button(TransportText.string("Remove loop")) { session.removeLoop() } }
        }
        .accessibilityIdentifier("transport.loop")
        .disabled(session.performance.contextActive)
        .opacity(session.performance.contextActive ? 0.35 : 1)
    }
}

// MARK: - Undo in the transport

/// 66 · Undo in the transport capsule (Logic for iPad keeps it beside the transport): a tap undoes the last edit,
/// touch and hold offers Redo and the edit history. Its label is not the header's "Undo", so each button names
/// one control for VoiceOver and the tests.
struct TransportUndoButton: View {
    @Bindable var session: Session

    private var locked: Bool { session.recording || session.armed }

    @ViewBuilder private var menu: some View {
        Button(TransportText.string("Redo"), systemImage: "arrow.uturn.forward") { session.redo() }
            .disabled(!session.history.canRedo || locked)
            .accessibilityIdentifier("transport.redo")
        Button(TransportText.string("Edit history"), systemImage: "clock.arrow.circlepath") { session.sheet = .history }
            .accessibilityIdentifier("transport.history")
    }

    var body: some View {
        Button { session.undo() } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(StudioTypography.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.primary)
                .opacity(session.history.canUndo ? 1 : 0.3)
                .frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.hitTarget / 2, plate: false))
        .contentShape(.contextMenuPreview, Circle())
        .contextMenu { menu }
        .accessibilityLabel(Text(TransportText.string("Undo last edit")))
        .accessibilityHint(Text(TransportText.string("Touch and hold for Redo and the edit history.")))
        .accessibilityActions {
            if session.history.canRedo && !locked { Button(TransportText.string("Redo")) { session.redo() } }
        }
        .accessibilityIdentifier("transport.undo")
        .disabled((!session.history.canUndo && !session.history.canRedo) || locked)
    }
}

// MARK: - The system's Undo

/// 66 · The song's history in the window's undo manager, so the system's three-finger swipe (left: Undo, right:
/// Redo), shake and ⌘Z on a keyboard undo and redo the song too. The app keeps its own history (`History`, with
/// the Undo buttons, the two-finger tap and the history sheet); this mirrors it one step per edit
/// (`SystemUndoMirror`): each new edit registers an undo action, a system undo or redo runs the app's and registers
/// the inverse, and the app's own Undo or Redo takes the system's step too while that step is ours on top.
/// It never opens undo groups of its own and only undoes an action it registered.
@MainActor final class SystemUndoBridge: NSObject {
    private weak var manager: UndoManager?
    private var marker = UndoMarker()
    private var perform: @MainActor (Bool) -> Void = { _ in }
    /// The app's own Undo or Redo moves the system's stack: the action runs without running the app's again.
    private var mirroring = false
    /// A system undo or redo runs the app's: the history change it makes is that same step.
    private var performing = false

    /// "Undo Song edit" in the system's Undo alert; also how the bridge knows its own action on top of the stack.
    private var actionName: String { TransportText.string("Song edit") }

    /// The window's undo manager (nil when the studio leaves its window). `perform(true)` redoes, `perform(false)` undoes.
    func attach(_ manager: UndoManager?, marker: UndoMarker, perform: @escaping @MainActor (Bool) -> Void) {
        self.perform = perform
        guard manager !== self.manager else { return }
        self.manager?.removeAllActions(withTarget: self)
        self.manager = manager
        self.marker = marker
        if marker.undoDepth > 0 { register(redo: false) }
    }

    /// The song's history changed (an edit, an undo, a redo, another song).
    func historyChanged(_ next: UndoMarker) {
        let previous = marker
        marker = next
        guard !performing, let manager else { return }
        for step in SystemUndoMirror.steps(from: previous, to: next) {
            switch step {
            case .register: register(redo: false)
            case .reset: manager.removeAllActions(withTarget: self)
            case .undo: mirror(redo: false)
            case .redo: mirror(redo: true)
            }
        }
    }

    private func register(redo: Bool) {
        guard let manager else { return }
        manager.registerUndo(withTarget: self, selector: redo ? #selector(redoStep(_:)) : #selector(undoStep(_:)), object: nil)
        manager.setActionName(actionName)
    }

    private func mirror(redo: Bool) {
        guard let manager, manager.groupingLevel == 0, !manager.isUndoing, !manager.isRedoing else { return }
        if redo {
            guard manager.canRedo, manager.redoActionName == actionName else { return }
        } else {
            guard manager.canUndo, manager.undoActionName == actionName else { return }
        }
        mirroring = true
        defer { mirroring = false }
        if redo { manager.redo() } else { manager.undo() }
    }

    @objc private func undoStep(_ object: Any?) { run(redo: false) }
    @objc private func redoStep(_ object: Any?) { run(redo: true) }

    /// Inside the manager's undo (or redo): the app's step, then the inverse for the other stack.
    private func run(redo: Bool) {
        if !mirroring {
            performing = true
            perform(redo)
            performing = false
        }
        register(redo: !redo)
    }
}

// MARK: - Catch playhead

/// 66 · «К плейхеду» (Logic's Catch Playhead): while the song plays with the playhead out of the visible bars
/// (the follow is off, or a hand scrolled them away), one tap brings the bars to it. The arrow points to it.
struct CatchPlayheadButton: View {
    let ahead: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: ahead ? "arrow.right.to.line" : "arrow.left.to.line")
                    .foregroundStyle(Color.mint)
                    .accessibilityHidden(true)
                Text(TransportText.string("Catch playhead")).foregroundStyle(.primary).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: StudioMetrics.hitTarget)
            .contentShape(Capsule())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.hitTarget / 2, plate: false))
        .luzGlass(in: Capsule())
        .accessibilityHint(Text(TransportText.string("Brings the bars to the playhead.")))
        .accessibilityIdentifier("grid.catch-playhead")
    }
}
