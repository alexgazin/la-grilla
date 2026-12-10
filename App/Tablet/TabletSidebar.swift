import SwiftUI
import MusicDomain

/// 66 · The split view's sidebar on iPad (December 2026 guidelines report: "on the left the parts, in the centre the
/// grid, on the right the inspector"): the song's parts, which select the part as the part chips do, and the songs,
/// which open here or, from their menu, in a window of their own (`TabletWindows`). Private songs stay in Projects,
/// behind Face ID. Everything here is also in the studio (the part chips and Projects), so the sidebar can stay hidden.
struct TabletSidebar: View {
    @Bindable var session: Session
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage("studio.pitchSpelling") private var spellingValue = PitchSpelling.automatic.rawValue

    /// The songs on this iPad, the most recently changed first (private ones stay in Projects).
    private var songs: [ProjectSummary] {
        session.entries.compactMap(\.summary).filter { !TabletPrivateSongs.contains($0.id) }.sorted { $0.modified > $1.modified }
    }

    var body: some View {
        List {
            SwiftUI.Section(TabletCopy.text("Parts")) {
                ForEach(Array(session.project.sections.enumerated()), id: \.element.id) { index, part in
                    partRow(part, index: index)
                }
            }
            SwiftUI.Section(TabletCopy.text("Songs")) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    songRow(song, index: index)
                }
                Button { session.sheet = .projects } label: {
                    Label(TabletCopy.text("All songs…"), systemImage: "folder")
                }
                .accessibilityIdentifier("ipad.sidebar.all-songs")
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(TabletCopy.text("Songs and parts"))
        .accessibilityIdentifier("ipad.sidebar")
    }

    private func partRow(_ part: MusicDomain.Section, index: Int) -> some View {
        let selected = part.id == session.section.id
        return Button { session.select(part) } label: {
            HStack {
                Text(verbatim: part.name).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: TabletCopy.format("%lld bars", max(1, part.length / barTicks))).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            .fontWeight(selected ? .semibold : .regular)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected ? Color.mint.opacity(0.14) : nil)
        .disabled(session.recording || session.armed)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("ipad.sidebar.part.\(index)")
    }

    private func songRow(_ song: ProjectSummary, index: Int) -> some View {
        let current = song.id == session.project.id
        return Button { if !current { Task { await session.openStored(song.id) } } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: song.name).lineLimit(1).fontWeight(current ? .semibold : .regular)
                Text(verbatim: details(song)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(current ? Color.mint.opacity(0.14) : nil)
        .contextMenu {
            Button(TabletCopy.text("Open in a new window"), systemImage: "macwindow.badge.plus") { TabletWindows.shared.open(song.id, with: openWindow) }
                .disabled(!supportsMultipleWindows || !TabletDevice.isPad)
        }
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("ipad.sidebar.song.\(index)")
    }

    private func details(_ song: ProjectSummary) -> String {
        let spelling = PitchSpelling(rawValue: spellingValue) ?? .automatic
        let key = MusicalNotation.pitchClassName(song.keyRoot, keyRoot: song.keyRoot, minor: song.minor, spelling: spelling) + " "
            + NSLocalizedString(song.minor ? "minor" : "major", comment: "Key mode")
        return String(format: NSLocalizedString("%lld BPM", comment: "Tempo"), Int(song.bpm)) + " · " + key
    }
}
