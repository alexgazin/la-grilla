import SwiftUI
import MusicDomain

/// 76 · The chord under the playhead as a pan player reads it: "Dm  D 1 4 6 8", and the next chords after it.
/// The numbers are the fields of the player's own pan (the ding is "D"), the same numbers as on the map.
struct HandpanChordLine: View {
    let session: Session
    let notes: [Int]
    @State private var memo = HandpanTimelineMemo()

    var body: some View {
        let state = current
        VStack(alignment: .leading, spacing: 4) {
            if let now = state.current {
                HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                    Text("Now").font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                    Text(verbatim: symbol(now)).font(.subheadline.weight(.bold))
                    Text(verbatim: tab(now)).font(.subheadline.monospaced()).lineLimit(1).minimumScaleFactor(0.7)
                }
                if !state.next.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                        Text("Next").font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                        ForEach(Array(state.next.prefix(2).enumerated()), id: \.offset) { _, span in
                            Text(verbatim: symbol(span) + "  " + tab(span)).font(.caption.monospaced()).foregroundStyle(Color.muted)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                }
            } else {
                Text("Add chords to see their field numbers here.").font(.footnote).foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("handpan.chordline")
    }

    private func symbol(_ span: ChordTones.Span) -> String {
        var chord = span.chord
        chord.root = ((chord.root + span.transpose) % 12 + 12) % 12
        return chord.symbol
    }

    private func tab(_ span: ChordTones.Span) -> String {
        let line = HandpanTab.line(ChordTones.highlight(span.chord, transpose: span.transpose), notes: notes)
        return line.isEmpty ? "–" : line
    }

    private var current: (current: ChordTones.Span?, next: [ChordTones.Span]) {
        HandpanTab.now(memo.timeline(session.project), tick: HandpanPosition.tick(session), next: 3)
    }
}

/// 76 · Where the player is: the playhead while playing or inside the chosen part, else the part's start.
enum HandpanPosition {
    @MainActor static func tick(_ session: Session) -> Int {
        let section = session.section
        let audio = session.audio
        let tick = audio.tick.isFinite ? max(0, Int(audio.tick)) : section.start
        let inSection = section.start <= tick && tick < section.start + section.length
        return audio.playing || inSection ? tick : section.start
    }
}

/// The song's chords, rebuilt only when the project or its revision changes.
private final class HandpanTimelineMemo {
    private var projectID: UUID?
    private var revision = -1
    private var spans: [ChordTones.Span] = []
    func timeline(_ project: Project) -> [ChordTones.Span] {
        if projectID != project.id || revision != project.revision {
            spans = ChordTones.timeline(project); projectID = project.id; revision = project.revision
        }
        return spans
    }
}

/// 76 · Short ideas for the player's own pan: a bar of fields over the chord now (with a bridge into the next chord)
/// and four-chord loops that fit the pan, away from the usual one. Everything is made of the pan's own fields.
struct HandpanIdeasView: View {
    @Bindable var session: Session
    let notes: [Int]
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var seed: UInt64 = 1
    @State private var shown: [HandpanPatterns.Shape] = []
    @State private var audition: Task<Void, Never>?

    private var timeline: [ChordTones.Span] { ChordTones.timeline(session.project) }
    private var state: (current: ChordTones.Span?, next: [ChordTones.Span]) { HandpanTab.now(timeline, tick: HandpanPosition.tick(session), next: 1) }
    private var bar: Int { max(0, min(HandpanPosition.tick(session) / barTicks, session.project.length / barTicks - 1)) }

    var body: some View {
        NavigationStack {
            List {
                if let now = state.current {
                    let highlight = ChordTones.highlight(now.chord, transpose: now.transpose)
                    let patterns = HandpanPatterns.suggestions(chord: highlight, notes: notes, count: 4, seed: seed, avoiding: shown)
                    SwiftUI.Section {
                        ForEach(Array(patterns.enumerated()), id: \.offset) { index, pattern in patternRow(pattern, index: index) }
                    } header: {
                        Text(verbatim: String(format: NSLocalizedString("Patterns over %@", comment: "Handpan ideas"), label(now)))
                    } footer: {
                        Text("A bar of eight steps; \"·\" is a rest. Every note is a field of your pan.")
                    }
                    if let next = state.next.first,
                       let link = HandpanPatterns.link(from: highlight, to: ChordTones.highlight(next.chord, transpose: next.transpose), notes: notes, seed: seed) {
                        SwiftUI.Section {
                            HStack {
                                Text(verbatim: link.tab).font(.title3.monospaced().weight(.semibold))
                                Spacer()
                                Button { play(link.fields.map { (field: $0, accent: $0 == link.fields.last) }) } label: { Image(systemName: "play.fill").frame(minWidth: 44, minHeight: 44) }
                                    .accessibilityLabel(Text("Play")).accessibilityIdentifier("handpan.ideas.link.play")
                            }
                        } header: {
                            Text(verbatim: String(format: NSLocalizedString("Bridge %@ → %@", comment: "Handpan ideas"), label(now), label(next)))
                        }
                    }
                } else {
                    SwiftUI.Section { Text("Add chords to the song first; the ideas follow them.").foregroundStyle(Color.muted) }
                }
                let ideas = HandpanIdeas.progressions(session.project, count: 3, seed: seed)
                if !ideas.isEmpty {
                    SwiftUI.Section {
                        ForEach(Array(ideas.enumerated()), id: \.offset) { index, idea in ideaRow(idea, index: index) }
                    } header: {
                        Text("Four chords that fit your pan")
                    } footer: {
                        Text("Not the usual four. \"Use here\" writes them into the chosen part.")
                    }
                }
                SwiftUI.Section {
                    Button {
                        shown = HandpanPatterns.suggestions(chord: state.current.map { ChordTones.highlight($0.chord, transpose: $0.transpose) } ?? .init(root: 0, tones: []),
                                                            notes: notes, count: 4, seed: seed, avoiding: shown).map(\.shape)
                        seed &+= 1
                        Luz.Haptics.selection()
                    } label: { Label("More ideas", systemImage: "arrow.triangle.2.circlepath").frame(minHeight: StudioMetrics.hitTarget) }
                        .accessibilityIdentifier("handpan.ideas.more")
                }
            }
            .navigationTitle(Text("Ideas for your pan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("handpan.ideas.done") } }
        }
        .onDisappear { audition?.cancel() }
        .accessibilityIdentifier("handpan.ideas")
    }

    private func label(_ span: ChordTones.Span) -> String {
        var chord = span.chord
        chord.root = ((chord.root + span.transpose) % 12 + 12) % 12
        return chord.symbol
    }

    private func patternRow(_ pattern: HandpanPatterns.Pattern, index: Int) -> some View {
        HStack(spacing: StudioMetrics.tight) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(pattern.shape.title)).font(.caption).foregroundStyle(Color.muted)
                Text(verbatim: pattern.tab).font(.body.monospaced().weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: StudioMetrics.micro)
            Button { play(pattern.steps.map { step in step.field.map { (field: $0, accent: step.accent) } }) } label: {
                Image(systemName: "play.fill").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("Play")).accessibilityIdentifier("handpan.ideas.play.\(index)")
            Button { add(pattern) } label: { Image(systemName: "plus.circle.fill").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Add to bar %d", comment: "Handpan ideas"), bar + 1)))
                .accessibilityIdentifier("handpan.ideas.add.\(index)")
        }
        .buttonStyle(.borderless)
    }

    private func ideaRow(_ idea: HandpanIdeas.Idea, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: idea.chords.map(\.symbol).joined(separator: "  ·  ")).font(.subheadline.weight(.semibold))
                Spacer(minLength: StudioMetrics.micro)
                Button("Use here") { useHere(idea) }.font(.caption.weight(.semibold)).buttonStyle(.borderless)
                    .frame(minHeight: 44).accessibilityIdentifier("handpan.ideas.use.\(index)")
            }
            Text(verbatim: idea.chords.map { HandpanTab.line(ChordTones.highlight($0), notes: notes) }.joined(separator: "  |  "))
                .font(.caption.monospaced()).foregroundStyle(Color.muted).lineLimit(2)
        }
    }

    private func add(_ pattern: HandpanPatterns.Pattern) {
        Luz.Haptics.selection()
        let trackID = track.id, target = bar
        session.edit { project in try HandpanPatterns.write(pattern, notes: notes, track: trackID, bar: target, in: &project) }
        session.showToast(String(format: NSLocalizedString("Added to bar %d", comment: "Handpan ideas"), target + 1))
    }

    private func useHere(_ idea: HandpanIdeas.Idea) {
        Luz.Haptics.selection()
        let sectionID = session.section.id
        session.edit { project in
            for (index, chord) in idea.chords.enumerated() {
                _ = try BackingEditor.setChord(chord, atBeat: index * 4, beats: 4, sectionID: sectionID, in: &project)
            }
        }
    }

    /// Plays the fields one eighth apart at the song's tempo; a nil keeps its place as a rest.
    private func play(_ sequence: [(field: Int, accent: Bool)?]) {
        audition?.cancel()
        guard session.ensureAudio(), let index = session.project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        let eighth = 30.0 / max(40, session.project.bpm)
        let pan = notes, midi = session.midi, instrument = track
        audition = Task { @MainActor in
            for item in sequence {
                if Task.isCancelled { return }
                if let item, pan.indices.contains(item.field) {
                    let pitch = pan[item.field]
                    _ = midi.playKey(pitch, down: true, track: instrument, index: index, velocity: item.accent ? 104 : 86)
                    try? await Task.sleep(for: .seconds(eighth))
                    _ = midi.playKey(pitch, down: false, track: instrument, index: index)
                } else {
                    try? await Task.sleep(for: .seconds(eighth))
                }
            }
        }
    }
}
