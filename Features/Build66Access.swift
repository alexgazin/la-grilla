import SwiftUI
import UIKit
import MusicDomain

// 66 · J: accessibility of the grid and the editors (design guidelines, December 2026: accessibility
// is measured by tasks). The words are in Access.strings, read through `AccessCopy`.

/// VoiceOver announcements after an edit made by a custom action, at most one each 0.3 s so a run of
/// actions is not read back as a queue.
@MainActor enum AccessAnnouncer {
    private static var last = Date.distantPast
    static func say(_ text: String) {
        guard UIAccessibility.isVoiceOverRunning, !text.isEmpty else { return }
        let now = Date()
        guard now.timeIntervalSince(last) >= 0.3 else { return }
        last = now
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}

/// The song as VoiceOver reads it (`AccessibleGridTable.matrix`), rebuilt only when the song or the
/// spelling changes. A reference type: reading or filling it never invalidates the view.
@MainActor final class GridSpeechCache {
    private var compilation = MusicCompilationCache()
    private var project: Project?
    private var spelling = ""
    private var value = AccessibleGridTable.Matrix(bars: [], tracks: [])

    func matrix(_ project: Project, spelling: PitchSpelling, notes: (() -> [CompiledNote])? = nil) -> AccessibleGridTable.Matrix {
        if self.project != project || self.spelling != spelling.rawValue {
            let compiled = notes?() ?? compilation.notes(project)
            value = AccessibleGridTable.matrix(project, notes: compiled) {
                MusicalNotation.chordSymbol($0, keyRoot: project.keyRoot, minor: project.minor, spelling: spelling)
            }
            self.project = project; self.spelling = spelling.rawValue
        }
        return value
    }

    func bar(at tick: Int, in project: Project, spelling: PitchSpelling, notes: (() -> [CompiledNote])? = nil) -> AccessibleGridTable.BarInfo? {
        let bars = matrix(project, spelling: spelling, notes: notes).bars
        let index = tick / barTicks
        return bars.indices.contains(index) ? bars[index] : nil
    }
}

// MARK: - Chord cells in the harmony lane

/// The chord tile's VoiceOver: "Am, Minor" (the symbol first, as the tests and Braille readers expect),
/// then "degree 6, Bar 9, Chorus, with bass and drums". Custom actions give every gesture of the tile
/// another path: the key's next or previous chord (in place of swiping on the tile), listen (touch and
/// hold) and move by a beat (hold and drag). The tile stays a button.
struct ChordCellAccessibility: ViewModifier {
    @Bindable var session: Session
    let event: ChordEvent?
    let patternID: UUID
    let slice: ArrangementChordSlice
    let spelling: PitchSpelling
    let bar: AccessibleGridTable.BarInfo?
    let locked: Bool
    let rotor: Namespace.ID

    private var project: Project { session.displayProject }
    private func symbol(_ chord: Chord) -> String {
        MusicalNotation.chordSymbol(chord, keyRoot: project.keyRoot, minor: project.minor, spelling: spelling)
    }
    private var label: String {
        guard let chord = event?.chord else { return AccessCopy.text("Add chord") }
        let kind = chord.customIntervals == nil ? chord.quality.label : NSLocalizedString("Custom chord", comment: "Chord formula label")
        return symbol(chord) + ", " + kind
    }

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: ChordSpeech.value(event?.chord, bar: bar, keyRoot: project.keyRoot, minor: project.minor)))
            .accessibilityActions {
                if !locked {
                    Button(AccessCopy.text("Next chord in the key")) { step(1) }
                    Button(AccessCopy.text("Previous chord in the key")) { step(-1) }
                }
                if let chord = event?.chord {
                    Button(AccessCopy.text("Listen")) { listen(chord) }
                    if !locked {
                        Button(AccessCopy.text("Move earlier by a beat")) { move(-ppq) }
                        Button(AccessCopy.text("Move later by a beat")) { move(ppq) }
                    }
                }
            }
            .accessibilityRotorEntry(id: slice.id, in: rotor)
            .accessibilityShowsLargeContentViewer { Text(verbatim: event.map { symbol($0.chord) } ?? AccessCopy.text("Add chord")) }
    }

    /// Writes the key's next (or previous) chord into the tile; an empty slot gets the tonic.
    private func step(_ direction: Int) {
        let keyRoot = session.project.keyRoot, minor = session.project.minor
        let next = ChordStepper.step(event?.chord, by: direction, keyRoot: keyRoot, minor: minor)
        if let event {
            session.edit { p in
                guard let i = p.patterns.firstIndex(where: { $0.id == patternID }), let n = p.patterns[i].chords.firstIndex(where: { $0.id == event.id }) else { return }
                p.patterns[i].chords[n].chord = next
            }
        } else if let part = session.project.sections.first(where: { $0.start <= slice.timelineTick && slice.timelineTick < $0.start + $0.length }) {
            let beat = (slice.timelineTick - part.start) / (barTicks / 4), beats = max(1, slice.duration / (barTicks / 4))
            session.edit { p in _ = try BackingEditor.setChord(next, atBeat: beat, beats: beats, sectionID: part.id, in: &p) }
        }
        Luz.Haptics.selection()
        AccessAnnouncer.say(symbol(next) + ", " + ChordSpeech.degree(next, keyRoot: keyRoot, minor: minor))
    }

    private func listen(_ chord: Chord) {
        let session = self.session
        session.previewHold(chord: chord)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            session.endHold()
        }
    }

    /// The same move as holding and dragging the tile: inside its pattern, by whole beats.
    private func move(_ delta: Int) {
        guard let event else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == patternID }), let n = p.patterns[i].chords.firstIndex(where: { $0.id == event.id }) else { return }
            p.patterns[i].chords[n].tick = max(0, min(p.patterns[i].length - event.duration, event.tick + delta))
        }
        Luz.Haptics.selection()
    }
}

/// The harmony lane's rotors: the first chord of each section, and the empty slots.
struct HarmonyLaneRotors: ViewModifier {
    let anchors: (sections: [AccessibleGridTable.Anchor], empty: [AccessibleGridTable.Anchor])
    let rotor: Namespace.ID
    func body(content: Content) -> some View {
        content
            .accessibilityRotor(Text(verbatim: AccessCopy.text("Sections"))) {
                ForEach(anchors.sections) { anchor in AccessibilityRotorEntry(Text(verbatim: anchor.label), id: anchor.id, in: rotor) }
            }
            .accessibilityRotor(Text(verbatim: AccessCopy.text("Empty bars"))) {
                ForEach(anchors.empty) { anchor in AccessibilityRotorEntry(Text(verbatim: anchor.label), id: anchor.id, in: rotor) }
            }
    }
}

// MARK: - The song table (U15, reworked in 66)

/// The song as a table for VoiceOver: a "Song" row of bars ("Bar 9, Chorus, Am7, bass and drums"),
/// then one row per track, bars as columns ("Bar 9, Drums: 12 hits"). Each row starts with its header.
/// Rotors: Bars, Sections, Parts, Chord changes and Empty bars. Tapping a cell selects its section and
/// moves the playhead to the bar.
struct GridAccessibleTable: View {
    @Bindable var session: Session
    @AppStorage("studio.pitchSpelling") private var spellingValue = PitchSpelling.automatic.rawValue
    @Namespace private var rotor
    @State private var cache = GridSpeechCache()
    @ScaledMetric(relativeTo: .caption) private var cellWidth: CGFloat = 116
    @ScaledMetric(relativeTo: .caption) private var headerWidth: CGFloat = 76

    var body: some View {
        let matrix = cache.matrix(session.displayProject, spelling: PitchSpelling(rawValue: spellingValue) ?? .automatic)
        VStack(alignment: .leading, spacing: 6) {
            Text("SONG TABLE").font(.caption.weight(.semibold)).tracking(1.1).foregroundStyle(Color.muted).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 2) {
                        header(AccessCopy.text("Song"))
                        ForEach(matrix.bars) { bar in
                            cell(text: bar.label, short: short(bar), bar: bar.bar, strong: !bar.isEmpty)
                                .accessibilityRotorEntry(id: "bar.\(bar.bar)", in: rotor)
                                .accessibilityIdentifier("grid.table.row.\(bar.bar)")
                        }
                    }
                    ForEach(Array(matrix.tracks.enumerated()), id: \.element.id) { index, track in
                        HStack(alignment: .top, spacing: 2) {
                            header(track.name).accessibilityRotorEntry(id: "track.\(index)", in: rotor)
                            ForEach(track.cells) { trackCell in
                                cell(text: track.label(trackCell), short: trackCell.text, bar: trackCell.bar, strong: trackCell.sounding)
                                    .accessibilityRotorEntry(id: "track.\(index).\(trackCell.bar)", in: rotor)
                                    .accessibilityIdentifier("grid.table.\(index).\(trackCell.bar)")
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityRotor("Bars") {
            ForEach(matrix.bars) { bar in AccessibilityRotorEntry(Text(verbatim: bar.label), id: "bar.\(bar.bar)", in: rotor) }
        }
        .accessibilityRotor(Text(verbatim: AccessCopy.text("Sections"))) {
            ForEach(matrix.sectionStarts, id: \.self) { start in
                AccessibilityRotorEntry(Text(verbatim: matrix.bars[start - 1].label), id: "bar.\(start)", in: rotor)
            }
        }
        .accessibilityRotor(Text(verbatim: AccessCopy.text("Parts"))) {
            ForEach(Array(matrix.tracks.enumerated()), id: \.element.id) { index, track in
                AccessibilityRotorEntry(Text(verbatim: track.name), id: "track.\(index)", in: rotor)
            }
        }
        .accessibilityRotor(Text(verbatim: AccessCopy.text("Chord changes"))) {
            ForEach(matrix.chordChanges, id: \.self) { bar in
                AccessibilityRotorEntry(Text(verbatim: matrix.bars[bar - 1].label), id: "bar.\(bar)", in: rotor)
            }
        }
        .accessibilityRotor(Text(verbatim: AccessCopy.text("Empty bars"))) {
            ForEach(matrix.emptyBars, id: \.self) { bar in
                AccessibilityRotorEntry(Text(verbatim: matrix.bars[bar - 1].label), id: "bar.\(bar)", in: rotor)
            }
        }
        .accessibilityIdentifier("grid.table")
    }

    /// "9 · Chorus" over the chords: what a sighted helper sees in the cell VoiceOver reads in full.
    private func short(_ bar: AccessibleGridTable.BarInfo) -> String {
        let chords = bar.chords.isEmpty ? "–" : bar.chords.joined(separator: " ")
        return "\(bar.bar) · \(bar.section)\n\(chords)"
    }

    private func header(_ name: String) -> some View {
        Text(verbatim: name).font(.caption.weight(.semibold)).foregroundStyle(Color.studioText)
            .lineLimit(2).multilineTextAlignment(.leading)
            .frame(width: headerWidth, alignment: .leading).frame(minHeight: 44)
            .accessibilityAddTraits(.isHeader)
    }

    private func cell(text: String, short: String, bar: Int, strong: Bool) -> some View {
        Button { seek(bar: bar) } label: {
            Text(verbatim: short).font(.caption2).foregroundStyle(strong ? Color.studioText : Color.muted)
                .lineLimit(3).multilineTextAlignment(.leading)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .frame(width: cellWidth, alignment: .topLeading).frame(minHeight: 44, alignment: .topLeading)
                .background(Color.raised.opacity(strong ? 0.9 : 0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false))
        .accessibilityLabel(Text(verbatim: text))
    }

    private func seek(bar: Int) {
        let tick = (bar - 1) * barTicks
        if let section = session.project.sections.first(where: { $0.start <= tick && tick < $0.start + $0.length }) { session.select(section) }
        session.audio.seek(tick)
    }
}
