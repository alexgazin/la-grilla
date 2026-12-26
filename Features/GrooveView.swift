import SwiftUI
import MusicDomain

// MARK: - 85 · Groove: ghost notes, swing and the snare's place
//
// Andrey, a handpan player and a teacher: ghost notes first, one swing for everything the drummer plays, and the snare a little ahead of or
// behind the grid. Three sliders over `Project.drumTouch`: a setting of how the drums are played, so the strokes in the patterns stay as they
// are. A drag is one step of Undo, and a playing song plays on with the new touch. The same card is on the backing sheet's Rhythm page and in
// a sheet of its own, which Jam, the drum track's menus and the search field open.

/// The texts of the three controls: the card, the row in Jam and VoiceOver say the same.
enum GrooveText {
    static func ghosts(_ amount: Double?) -> String {
        guard let amount else { return asWritten }
        let percent = Int((amount * 100).rounded())
        return switch percent {
        case ...0: NSLocalizedString("None", comment: "Ghost notes")
        case ..<35: String(format: NSLocalizedString("%d%%, a few", comment: "Ghost notes"), percent)
        case ..<65: String(format: NSLocalizedString("%d%%, medium", comment: "Ghost notes"), percent)
        case ..<100: String(format: NSLocalizedString("%d%%, many", comment: "Ghost notes"), percent)
        default: NSLocalizedString("Dense", comment: "Ghost notes")
        }
    }

    static func swing(_ ratio: Double?) -> String {
        guard let ratio else { return asWritten }
        let percent = Int((ratio * 100).rounded())
        return percent <= 50 ? NSLocalizedString("Straight", comment: "Swing") : "\(percent)%"
    }

    static func snare(_ offset: Double?) -> String {
        let milliseconds = Int((offset ?? 0).rounded())
        if milliseconds == 0 { return NSLocalizedString("On the grid", comment: "Snare") }
        return String(format: NSLocalizedString(milliseconds < 0 ? "%d ms earlier" : "%d ms later", comment: "Snare"), abs(milliseconds))
    }

    static var asWritten: String { NSLocalizedString("As written", comment: "Groove") }

    /// "Ghost notes: 45%, medium · Snare: 8 ms later": what the song changes, or what the card is for.
    static func summary(_ touch: DrumTouch?) -> String {
        guard let touch = touch?.stored else { return NSLocalizedString("Ghost notes, swing, snare", comment: "Groove") }
        func line(_ title: String, _ value: String) -> String { NSLocalizedString(title, comment: "Groove") + ": " + value }
        var parts: [String] = []
        if touch.ghosts != nil { parts.append(line("Ghost notes", ghosts(touch.ghosts))) }
        if touch.swing != nil { parts.append(line("Swing", swing(touch.swing))) }
        if (touch.snareOffset ?? 0) != 0 { parts.append(line("Snare drum", snare(touch.snareOffset))) }
        return parts.joined(separator: " · ")
    }
}

extension Session {
    /// The drums can be changed now: not while a take is recorded or a performance is open.
    var grooveLocked: Bool { recording || armed || performance.contextActive }

    /// One movement of a control. Every movement of a drag joins the same step of Undo; `last` ends it.
    func setGroove(last: Bool, _ change: (inout DrumTouch) -> Void) {
        var touch = project.drumTouch ?? DrumTouch()
        change(&touch)
        let next = touch.stored
        if next != project.drumTouch?.stored { coalescedMusicEdit { song in song.drumTouch = next } }
        if last { mixerGesture = false }
    }

    /// One tap (the card's menu): a step of its own.
    func resetGroove(_ change: (inout DrumTouch) -> Void) {
        var touch = project.drumTouch ?? DrumTouch()
        change(&touch)
        let next = touch.stored
        edit { song in song.drumTouch = next }
        Luz.Haptics.selection()
    }
}

/// The three controls of the whole song's drums.
struct GrooveCard: View {
    @Bindable var session: Session

    private var touch: DrumTouch { session.project.drumTouch ?? DrumTouch() }

    var body: some View {
        let written = DrumTouch.writtenSwing(of: session.project)
        VStack(alignment: .leading, spacing: 14) {
            header
            if written == nil {
                Text("No drums in the song yet. Add a beat first.").font(.caption).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("groove.empty")
            }
            VStack(alignment: .leading, spacing: 14) {
                GrooveSlider(title: "Ghost notes", id: "groove.ghosts", value: touch.ghosts, start: 0, range: DrumTouch.ghostRange,
                             low: Text("None"), high: Text("Dense"), fit: { ($0 * 100).rounded() / 100 }, text: GrooveText.ghosts, starts: { session.mixerGesture = false }) { value, last in
                    session.setGroove(last: last) { $0.ghosts = value }
                }
                GrooveSlider(title: "Swing", id: "groove.swing", value: touch.swing, start: written ?? 0.5, range: DrumTouch.swingRange,
                             low: Text("Straight"), high: Text(verbatim: "75%"), fit: { ($0 * 100).rounded() / 100 }, text: GrooveText.swing, starts: { session.mixerGesture = false }) { value, last in
                    session.setGroove(last: last) { $0.swing = value }
                }
                // The grid holds the finger for a moment, so the middle is found without looking.
                GrooveSlider(title: "Snare drum", id: "groove.snare", value: touch.snareOffset, start: 0, range: DrumTouch.snareOffsetRange,
                             low: Text("Earlier"), middle: Text("On the grid"), high: Text("Later"), fit: { abs($0) < 1.5 ? 0 : $0.rounded() }, text: GrooveText.snare, starts: { session.mixerGesture = false }) { value, last in
                    session.setGroove(last: last) { $0.snareOffset = value }
                }
            }
            .disabled(written == nil)
            Text("Ghost notes are quiet strokes between the main ones. Swing also moves the bass and the melodies that play on the grid. The beat you wrote stays as it is.")
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .modifier(StudioSurface())
        .disabled(session.grooveLocked)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groove.card")
    }

    private var header: some View {
        HStack(spacing: 8) {
            SmallHeading(text: "Drums of the whole song")
            Spacer(minLength: 4)
            Menu {
                Button("Ghost notes as written") { session.resetGroove { $0.ghosts = nil } }.disabled(touch.ghosts == nil).accessibilityIdentifier("groove.reset.ghosts")
                Button("Swing as written") { session.resetGroove { $0.swing = nil } }.disabled(touch.swing == nil).accessibilityIdentifier("groove.reset.swing")
                Button("Snare on the grid") { session.resetGroove { $0.snareOffset = nil } }.disabled(touch.snareOffset == nil).accessibilityIdentifier("groove.reset.snare")
                Button("Everything as written") { session.resetGroove { $0 = DrumTouch() } }.disabled(touch.isNeutral).accessibilityIdentifier("groove.reset.all")
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Color.studioText).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Reset the groove").accessibilityIdentifier("groove.reset")
        }
    }
}

/// One control: its name and value in words, the slider, and what its ends mean.
private struct GrooveSlider: View {
    let title: LocalizedStringKey
    let id: String
    /// The song's value; nil: as written, and the slider stands at `start`.
    let value: Double?
    let start: Double
    let range: ClosedRange<Double>
    let low: Text
    var middle: Text?
    let high: Text
    /// The nearest value the song stores.
    let fit: (Double) -> Double
    let text: (Double?) -> String
    let starts: () -> Void
    let set: (_ value: Double, _ last: Bool) -> Void
    @State private var hold = SliderHold()
    @Environment(\.dynamicTypeSize) private var typeSize

    /// What the finger chose, else the song's.
    private var shown: Double? { hold.value.map(fit) ?? value }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Side by side, or one under the other when the text is large.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { name; Spacer(minLength: 8); reading }
                VStack(alignment: .leading, spacing: 2) { name; reading }
            }
            .accessibilityHidden(true)
            // Seven changes a second at most while the finger moves, each heard at once, and the last one always.
            SteadySlider(value: value ?? start, in: range, hold: $hold, pace: 0.14, starts: starts, moves: { new in move(new, last: false) }, settles: { new in move(new, last: true) },
                         caption: { Text(title) })
                .tint(.drums).frame(minHeight: 44)
                .accessibilityLabel(Text(title)).accessibilityValue(Text(verbatim: text(shown))).accessibilityIdentifier(id)
            if !typeSize.isAccessibilitySize { ends }
        }
    }

    private var name: some View { Text(title).font(StudioTypography.action).foregroundStyle(Color.studioText) }
    private var reading: some View { Text(verbatim: text(shown)).font(.subheadline.monospacedDigit()).foregroundStyle(shown == nil ? Color.muted : Color.studioText) }

    private var ends: some View {
        HStack(spacing: 4) {
            low.frame(maxWidth: .infinity, alignment: .leading)
            if let middle { middle.frame(maxWidth: .infinity) }
            high.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption2).foregroundStyle(Color.muted).accessibilityHidden(true)
    }

    private func move(_ new: Double, last: Bool) {
        let next = min(range.upperBound, max(range.lowerBound, fit(new)))
        // The ends and the middle of the snare are felt.
        if !last, next != value, next == 0 || next == range.lowerBound || next == range.upperBound { Luz.Haptics.selection() }
        set(next, last)
    }
}

/// One row that says what the drums do now.
private struct GrooveRow: View {
    let touch: DrumTouch?
    let chevron: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path").font(.title3).foregroundStyle(Color.drums).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Groove").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                Text(verbatim: GrooveText.summary(touch)).font(.caption).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: chevron).foregroundStyle(Color.muted).accessibilityHidden(true)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .modifier(StudioSurface())
    }
}

/// The way into the controls from Jam: the drums' own screen.
struct GrooveEntry: View {
    @Bindable var session: Session

    var body: some View {
        Button { session.presentEditor(.drumTouch) } label: { GrooveRow(touch: session.project.drumTouch, chevron: "chevron.right") }
            .buttonStyle(.plain)
            .disabled(session.grooveLocked)
            .accessibilityIdentifier("jam.groove")
    }
}

/// The controls on the backing sheet's Rhythm page: a row that opens in place and stays as it was left, so the beats keep their place under it.
struct GrooveDisclosure: View {
    @Bindable var session: Session
    @AppStorage("backing.groove.open") private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(reduceMotion ? nil : Luz.Motion.snap) { open.toggle() } } label: {
                GrooveRow(touch: session.project.drumTouch, chevron: open ? "chevron.up" : "chevron.down")
            }
            .buttonStyle(.plain)
            .accessibilityValue(LocalizedStringKey(open ? "Expanded" : "Collapsed"))
            .accessibilityIdentifier("backing.groove")
            if open { GrooveCard(session: session).transition(.opacity) }
        }
    }
}

/// The controls over any screen, at half height: the song stays in view and plays on.
struct GrooveSheet: View {
    @Bindable var session: Session

    var body: some View {
        NavigationStack {
            ScrollView { GrooveCard(session: session).padding(16) }
                .navigationTitle("Groove").navigationBarTitleDisplayMode(.inline)
                // 66 · HIG Sheets: every choice is heard at once and is one Undo, so there is one Close and nothing to confirm.
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "groove.close") { session.sheet = nil } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                            .disabled(!session.history.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("groove.undo")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { session.togglePlay() } label: { Image(systemName: session.audio.playing ? "stop.fill" : "play.fill") }
                            .accessibilityLabel(LocalizedStringKey(session.audio.playing ? "Stop" : "Play")).accessibilityIdentifier("groove.listen")
                    }
                }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
}
