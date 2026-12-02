import SwiftUI
import GameController
import MusicDomain

// 61 · How screens present on iPad (BUILD61_ARCHITECT §A4.2 `TabletPresentation`, design §4.6, §4.8). Every helper
// here leaves the iPhone exactly as it was: outside the tablet shell `\.tablet` is `.phone`, and the modifiers return
// the iPhone's own presentation or the content unchanged.

extension View {
    /// `luzPanel`: what edits the canvas and must leave it visible and playing. On the iPhone and in iPad windows
    /// under 1,000 pt it is the iPhone's sheet (the same `sheet(item:onDismiss:content:)` call); from 1,000 pt it is
    /// an inspector column (360 pt, 400 when wide), matte, beside the canvas, which narrows instead of being covered.
    func luzPanel<Item: Identifiable, Panel: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                   @ViewBuilder content: @escaping (Item) -> Panel) -> some View {
        modifier(LuzPanelItem(item: item, onDismiss: onDismiss, panel: content))
    }

    /// `luzPanel` for a flag (design §4.6), for the panels that groups T and J present.
    func luzPanel<Panel: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                               @ViewBuilder content: @escaping () -> Panel) -> some View {
        modifier(LuzPanelFlag(isPresented: isPresented, onDismiss: onDismiss, panel: content))
    }
}

private struct LuzPanelItem<Item: Identifiable, Panel: View>: ViewModifier {
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let panel: (Item) -> Panel
    @Environment(\.tablet) private var tablet

    @ViewBuilder func body(content: Content) -> some View {
        if tablet.inspectorIsColumn {
            content.inspector(isPresented: shown) { column }
        } else {
            content.sheet(item: $item, onDismiss: onDismiss, content: panel)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { item != nil }, set: { visible in if !visible { close() } })
    }

    @ViewBuilder private var column: some View {
        if let item {
            TabletInspector(width: tablet.layout.inspectorWidth, close: { close() }) { panel(item) }
        }
    }

    private func close() {
        guard item != nil else { return }
        item = nil
        onDismiss?()
    }
}

private struct LuzPanelFlag<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let onDismiss: (() -> Void)?
    let panel: () -> Panel
    @Environment(\.tablet) private var tablet

    @ViewBuilder func body(content: Content) -> some View {
        if tablet.inspectorIsColumn {
            content.inspector(isPresented: shown) {
                TabletInspector(width: tablet.layout.inspectorWidth, close: { close() }) { panel() }
            }
        } else {
            content.sheet(isPresented: $isPresented, onDismiss: onDismiss, content: panel)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { isPresented }, set: { visible in if !visible { close() } })
    }

    private func close() {
        guard isPresented else { return }
        isPresented = false
        onDismiss?()
    }
}

/// The inspector column: matte, a close button at the top (`ipad.inspector.close`), the panel's own navigation
/// below. The container is `ipad.inspector` (design §4.10).
private struct TabletInspector<Panel: View>: View {
    let width: Double
    let close: () -> Void
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                Button { close() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundStyle(Color.muted).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(TabletCopy.text("Close the panel"))
                .accessibilityIdentifier("ipad.inspector.close")
            }
            .padding(.horizontal, 8)
            panel().environment(\.luzPanelClose, close)
        }
        .background(Color.ink)
        .tint(.mint)
        .inspectorColumnWidth(CGFloat(width))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ipad.inspector")
    }
}

/// The inspector column has no presentation for `dismiss` to end, so a panel's Done and Cancel call this when it is
/// set (`TabletInspector`) and `dismiss` otherwise (a sheet, and every iPhone).
private struct LuzPanelCloseKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}

extension EnvironmentValues {
    var luzPanelClose: (() -> Void)? {
        get { self[LuzPanelCloseKey.self] }
        set { self[LuzPanelCloseKey.self] = newValue }
    }
}

/// Pointer hover on iPad (design §4.8): the system highlight on clips, cells and controls; never on pads, keys or
/// steps, which are instruments. Nothing on the iPhone.
struct TabletHover: ViewModifier {
    @Environment(\.tablet) private var tablet

    @ViewBuilder func body(content: Content) -> some View {
        if tablet.layout.isTablet { content.hoverEffect(.highlight) } else { content }
    }
}

/// A floating panel centred and no wider than `maxWidth` on the tablet (the Grid's hint rail and tools, design §4.2);
/// unchanged on the iPhone.
struct TabletCentered: ViewModifier {
    var maxWidth = TabletLayout.consoleMaxWidth
    @Environment(\.tablet) private var tablet

    @ViewBuilder func body(content: Content) -> some View {
        if tablet.layout.isTablet { content.frame(maxWidth: CGFloat(maxWidth)).frame(maxWidth: .infinity) } else { content }
    }
}

/// The size of each session sheet on iPad (design §4.6). Panels open as sheets until they are routed into the
/// inspector; full-screen editors stay full screen.
enum TabletPresentation {
    enum Kind: Equatable { case panel, page, form, fullScreen, sheet }

    static func kind(_ sheet: Session.Sheet) -> Kind {
        switch sheet {
        case .studioMix, .dynamics, .stemMix, .roomPanel, .plugins, .sections, .automation, .audioTracks: .panel
        case .notes, .voice, .practicePlayer, .stemNotes, .master, .harmony, .vj: .page
        case .export, .projects, .settings, .soundPacks, .newProject, .help, .whatsNew: .form
        case .perform, .karaoke: .fullScreen
        default: .sheet
        }
    }
}

/// `.page` (centred, about 700 pt) for the large editors and `.form` (540 pt) for Export, Projects and Settings, on
/// iPad only; the iPhone's sheets are untouched.
struct TabletSheetSizing: ViewModifier {
    let sheet: Session.Sheet

    @ViewBuilder func body(content: Content) -> some View {
        if TabletDevice.isPad {
            switch TabletPresentation.kind(sheet) {
            case .page: content.presentationSizing(.page)
            case .form, .panel: content.presentationSizing(.form)
            case .fullScreen, .sheet: content
            }
        } else {
            content
        }
    }
}

/// Keyboard state for the pointer (design §4.5, §4.8): ⌥ held while a fader is dragged on iPad.
enum TabletPointer {
    @MainActor static var optionHeld: Bool {
        guard let keyboard = GCKeyboard.coalesced?.keyboardInput else { return false }
        return keyboard.button(forKeyCode: .leftAlt)?.isPressed == true || keyboard.button(forKeyCode: .rightAlt)?.isPressed == true
    }

    /// The fader's travel scale: ×0.1 with ⌥ on the tablet, 1 everywhere else (the iPhone never asks the keyboard).
    @MainActor static func faderScale(_ tablet: TabletContext) -> Double {
        tablet.layout.isTablet && optionHeld ? TabletLayout.fineFaderScale : 1
    }
}
