import SwiftUI
import MusicDomain

/// I9 · The words of the selected section, with syllables counted against the notes
/// of the melody and laid under them in one Undo step.
struct LyricsView: View {
    @Bindable var session: Session
    @State private var text = ""
    @State private var loadedSection: UUID?
    /// 57: rhymes for the current stanza, and the song form from these lyrics.
    @State private var showRhymes = false
    @State private var showForm = false

    private var melody: (patternIndex: Int, notes: [NoteEvent])? {
        let section = session.section
        guard let track = session.project.tracks.first(where: { $0.id == session.noteTrackID }) ?? session.project.tracks.first(where: { $0.role == .melody }),
              let clip = track.clips.first(where: { $0.start <= section.start && section.start < $0.start + $0.length }),
              let index = session.project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { return nil }
        return (index, session.project.patterns[index].notes ?? [])
    }
    private var syllableCount: Int { text.components(separatedBy: .newlines).flatMap(Syllables.line).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if text.isEmpty, ArtPlate.exists("empty-lyrics") { ArtPlate(asset: "empty-lyrics", height: 120) }
                    Text(verbatim: String(format: NSLocalizedString("Words for “%@”. One line per phrase; type hyphens to split syllables your way (лю-бовь).", comment: "Lyrics"), session.section.name))
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $text).font(.body).frame(minHeight: 180).scrollContentBackground(.hidden)
                        .padding(8).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                        .accessibilityIdentifier("lyrics.text")
                    // 57: syllables per line against the part, with the rhyme letters.
                    LyricsFitPanel(text: text, total: fitTarget)
                    wordTools
                    if let melody {
                        let balance = syllableCount - melody.notes.count
                        Text(verbatim: balanceText(balance))
                            .font(.callout).foregroundStyle(balance == 0 ? Color.mint : Color.drums).accessibilityIdentifier("lyrics.balance")
                        Button { apply(layOnNotes: true) } label: { Text("Save and place under the notes").frame(maxWidth: .infinity, minHeight: 48) }
                            .buttonStyle(StudioActionStyle()).disabled(melody.notes.isEmpty || session.recording || session.armed)
                            .accessibilityIdentifier("lyrics.place")
                    } else {
                        Text("Add a melody track to place the words under notes.").font(.caption).foregroundStyle(Color.muted)
                    }
                    Button { apply(layOnNotes: false) } label: { Text("Save words").frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(StudioActionStyle(color: .mint, prominent: false)).disabled(session.recording || session.armed)
                        .accessibilityIdentifier("lyrics.save")
                    Text("Words travel with the project and are written into MIDI as lyrics.").font(.caption).foregroundStyle(Color.muted)
                }.padding(18)
            }
            .background(Color.ink)
            .navigationTitle("Lyrics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { session.sheet = nil }.accessibilityIdentifier("lyrics.close") } }
        }
        .tint(.mint)
        .onAppear { if loadedSection != session.section.id { text = session.section.lyrics ?? ""; loadedSection = session.section.id } }
        // 58: the rhyme sheet sits on a partial detent, so the system glass shows through; the
        // full-height form paints its own graphite, so neither sets presentationBackground.
        .sheet(isPresented: $showRhymes) {
            RhymeHelperView(session: session, text: $text, total: fitTarget, close: { showRhymes = false })
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showForm) {
            LyricsFormView(session: session, initialText: allLyrics, close: { showForm = false })
        }
    }

    private func balanceText(_ balance: Int) -> String {
        if balance == 0 { return NSLocalizedString("Every note has a syllable.", comment: "Lyrics") }
        return balance > 0 ? String(format: NSLocalizedString("%lld syllables more than notes.", comment: "Lyrics"), balance)
            : String(format: NSLocalizedString("%lld notes without words.", comment: "Lyrics"), -balance)
    }

    /// Syllables this part holds: its melody's notes, or about six per bar.
    private var fitTarget: Int? {
        let target = SyllableFit.target(session.project, sectionID: session.section.id, trackID: session.noteTrackID)
        return target > 0 ? target : nil
    }

    /// The words of the whole song, this part's unsaved text in its place.
    private var allLyrics: String {
        session.project.sections.map { $0.id == session.section.id ? text : ($0.lyrics ?? "") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private var wordTools: some View {
        HStack(spacing: 8) {
            Button { showRhymes = true } label: { Label("Rhymes", systemImage: "text.word.spacing").frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(StudioActionStyle(color: .mint, prominent: false)).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("lyrics.rhymes")
            Button { showForm = true } label: { Label("Form from lyrics", systemImage: "rectangle.split.3x1").frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(StudioActionStyle(color: .mint, prominent: false)).disabled(session.recording || session.armed)
                .accessibilityIdentifier("lyrics.form")
        }
    }

    private func apply(layOnNotes: Bool) {
        let sectionID = session.section.id, words = String(text.prefix(4000))
        let laid = layOnNotes ? melody.map { ($0.patternIndex, Syllables.assign(words, to: $0.notes).notes) } : nil
        session.edit { p in
            if let index = p.sections.firstIndex(where: { $0.id == sectionID }) { p.sections[index].lyrics = words.isEmpty ? nil : words }
            if let laid { p.patterns[laid.0].notes = laid.1 }
        }
        session.showToast(layOnNotes ? "Words placed" : "Words saved")
    }
}
