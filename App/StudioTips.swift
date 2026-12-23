import MusicDomain
import SwiftUI
import TipKit

// MARK: - 66 · K: TipKit at the moments that matter
//
// HIG Onboarding (the guidelines report, December 2026): teach in context, next to the control, one tip at a time
// instead of a tour. Four moments: the first chord, the loop, Claude and export. `Tips.configure` runs once, from
// `LaGrillaApp.init`. Under UI tests every tip stays hidden unless a test passes `--tipkit` (then the datastore
// starts empty and tips show at once). The gesture tips of U24 (`CoachTipBanner`) stay as they were and give way
// while a moment tip is on screen.

/// Called once from `LaGrillaApp.init`, before the audio session is configured.
enum StudioOnboarding {
    @MainActor static func prepare() {
        FirstRun.shared.noteLaunch()
        StudioTips.configure()
    }
}

enum StudioTips {
    /// Tips can show: always in the app, and in a UI test only with `--tipkit`.
    static var enabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("--uitesting") || arguments.contains("--tipkit")
    }

    @MainActor static func configure() {
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains("--uitesting")
        if testing {
            if arguments.contains("--tipkit") { try? Tips.resetDatastore() } else { Tips.hideAllTipsForTesting() }
        }
        // One new tip an hour at most in the app (the report: one a session); at once in a test that asks for tips.
        try? Tips.configure([.displayFrequency(testing ? .immediate : .hourly), .datastoreLocation(.applicationDefault)])
    }

    enum Moment { case chordChanged, played, edited }

    /// One more of a moment (`StudioMomentDonations`). The rules ask for eight at most and every new value goes to TipKit's
    /// store, so the count stops at a hundred.
    ///
    /// 84: TipKit parameters instead of donated events. With rules on the number of an event's donations the first-chord
    /// tip left and the loop tip never followed, in both tries of its test on iOS 26 (Apple's forum knows such rules that
    /// are not looked at again when a donation comes in). A parameter's rules are, whenever its value changes.
    @MainActor static func count(_ moment: Moment) {
        guard enabled else { return }
        switch moment {
        case .chordChanged: if FirstChordTip.chords < 100 { FirstChordTip.chords += 1 }
        case .played: if ExportTip.plays < 100 { ExportTip.plays += 1 }
        case .edited: if ClaudeTip.edits < 100 { ClaudeTip.edits += 1 }
        }
    }

    /// Opening the place a tip points to is the tip's action: it never shows again.
    @MainActor static func opened(_ sheet: Session.Sheet?) {
        guard enabled, let sheet else { return }
        switch sheet {
        case .export, .bandSheet: ExportTip().invalidate(reason: .actionPerformed)
        case .assistant, .aiComposer, .wholeSong: ClaudeTip().invalidate(reason: .actionPerformed)
        default: break
        }
    }
}

/// The first moment: a chord changed by hand teaches the grid faster than any page.
struct FirstChordTip: Tip {
    /// Chords changed by hand, kept between launches.
    @Parameter static var chords: Int = 0

    var id: String { "studio.first-chord" }
    var title: Text { Text(verbatim: OnboardingCopy.text("Change a chord")) }
    var message: Text? { Text(verbatim: OnboardingCopy.text("Tap a chord in the grid and pick another. The loop keeps playing, so you hear it on the next pass.")) }
    var image: Image? { Image(systemName: "hand.tap") }
    var rules: [Rule] {
        #Rule(Self.$chords) { $0 == 0 }
    }
}

/// After the first chord: the loop holds the part while you write over it.
struct LoopTip: Tip {
    var id: String { "studio.loop" }
    var title: Text { Text(verbatim: OnboardingCopy.text("The loop follows the part")) }
    var message: Text? { Text(verbatim: OnboardingCopy.text("Tap a part above the grid to loop it while you write. Tap the loop button to let the whole song play on.")) }
    var image: Image? { Image(systemName: "repeat") }
    var rules: [Rule] {
        #Rule(FirstChordTip.$chords) { $0 >= 1 }
    }
}

/// After a few edits by hand: Claude can take the next step from what is there.
struct ClaudeTip: Tip {
    /// Edits of any kind, kept between launches.
    @Parameter static var edits: Int = 0

    var id: String { "studio.claude" }
    var title: Text { Text(verbatim: OnboardingCopy.text("Ask Claude for the next part")) }
    var message: Text? { Text(verbatim: OnboardingCopy.text("Claude can write a chorus, a bass line or a melody from what you already have. You hear it before you apply it, and one Undo takes it back. Open it with the Claude button in the tools.")) }
    var image: Image? { Image(systemName: "sparkles") }
    var rules: [Rule] {
        #Rule(Self.$edits) { $0 >= 3 }
    }
}

/// Once the song has grown: everything leaves the iPhone as files you keep.
struct ExportTip: Tip {
    /// Times the song was started, kept between launches.
    @Parameter static var plays: Int = 0

    var id: String { "studio.export" }
    var title: Text { Text(verbatim: OnboardingCopy.text("Your song, as files you keep")) }
    var message: Text? { Text(verbatim: OnboardingCopy.text("Export makes the mix, stems, MIDI, a chord chart PDF or a 9:16 video right on this iPhone, no account needed. Tap Export at the top.")) }
    var image: Image? { Image(systemName: "square.and.arrow.up") }
    var rules: [Rule] {
        #Rule(ClaudeTip.$edits) { $0 >= 8 }
        #Rule(Self.$plays) { $0 >= 3 }
    }
}

/// Shows the first moment tip that TipKit says is due, one at a time, above the grid. Reports whether one shows,
/// so the gesture tips of U24 wait. Identifiers: `tipkit.first-chord`, `tipkit.loop`, `tipkit.claude`, `tipkit.export`.
struct MomentTipRail: View {
    @Binding var showing: Bool
    @State private var due: Set<String> = []

    private static let order = ["first-chord", "loop", "claude", "export"]

    var body: some View {
        let current = Self.order.first { due.contains($0) }
        VStack(spacing: 0) {
            // A zero-height anchor that is always there, so the watches run while no tip shows.
            Color.clear.frame(height: 0).accessibilityHidden(true)
                .task { for await show in FirstChordTip().shouldDisplayUpdates { mark("first-chord", show) } }
                .task { for await show in LoopTip().shouldDisplayUpdates { mark("loop", show) } }
                .task { for await show in ClaudeTip().shouldDisplayUpdates { mark("claude", show) } }
                .task { for await show in ExportTip().shouldDisplayUpdates { mark("export", show) } }
            if let current {
                tip(current)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("tipkit.\(current)")
            }
        }
        .onChange(of: current != nil, initial: true) { _, value in showing = value }
    }

    @ViewBuilder private func tip(_ name: String) -> some View {
        switch name {
        case "first-chord": TipView(FirstChordTip())
        case "loop": TipView(LoopTip())
        case "claude": TipView(ClaudeTip())
        default: TipView(ExportTip())
        }
    }

    private func mark(_ name: String, _ show: Bool) {
        if show { due.insert(name) } else { due.remove(name) }
    }
}

/// Counts the moments from what the studio does: a chord that changed, Play, an edit (at most one every two
/// seconds, so a drag is one), and opening Export or Claude (their tips are done). Nothing leaves the device.
/// The watching happens in a small background view, so the transport's clock never redraws the studio; with tips
/// off (UI tests without `--tipkit`) nothing is added at all.
struct StudioMomentDonations: ViewModifier {
    let session: Session

    func body(content: Content) -> some View {
        content.background {
            if StudioTips.enabled { StudioMomentProbe(session: session).accessibilityHidden(true) }
        }
    }
}

private struct StudioMomentProbe: View {
    let session: Session
    @State private var songID: UUID?
    @State private var chords: [[ChordEvent]] = []
    @State private var lastEdit = Date.distantPast

    var body: some View {
        Color.clear
            .onAppear { remember(session.project) }
            .onChange(of: session.project.id) { _, _ in remember(session.project) }
            .onChange(of: session.project.revision) { _, _ in changed(session.project) }
            .onChange(of: session.audio.playing) { _, playing in if playing { StudioTips.count(.played) } }
            .onChange(of: session.sheet) { _, sheet in StudioTips.opened(sheet) }
            // 84: the loop switched by hand; a song that opens with the loop its parts ask for ended the tip unseen.
            .onChange(of: session.loopTouched) { _, _ in LoopTip().invalidate(reason: .actionPerformed) }
    }

    private func remember(_ project: Project) {
        songID = project.id
        chords = project.patterns.map(\.chords)
    }

    private func changed(_ project: Project) {
        guard songID == project.id else { remember(project); return }
        let now = project.patterns.map(\.chords)
        if now != chords {
            StudioTips.count(.chordChanged)
            FirstChordTip().invalidate(reason: .actionPerformed)
        }
        chords = now
        if Date().timeIntervalSince(lastEdit) >= 2 {
            lastEdit = Date()
            StudioTips.count(.edited)
        }
    }
}
