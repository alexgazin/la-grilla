import Foundation

// MARK: - 74 · A chord instrument per part
//
// A plan's `instruments.chords` is one sound for the whole song. A part may name another (`BackingPlan.Part.instrument`:
// a handpan intro, then an overdriven guitar). The chord track keeps the song's sound; each other instrument gets a
// track of its own that plays the chord track's own compiled notes of the parts that name it, and the chord track
// rests in those parts (the way `GuitarPhrases` and `IntroLead` hand a part to another track).
public enum PartInstruments {
    /// One part's wish: the section and the instrument words as Claude wrote them.
    public struct Wish: Equatable, Sendable {
        public var sectionID: UUID
        public var asked: String
        public init(sectionID: UUID, asked: String) { self.sectionID = sectionID; self.asked = asked }
    }

    /// The most tracks a song has.
    static let trackLimit = 8

    /// Gives the parts their instruments. Returns the ids of the tracks it added. A locked chord track, a song without
    /// one, an unknown id, or a full song leaves the parts as they are (each but the first listed in `repairs`).
    @discardableResult
    public static func perform(_ project: inout Project, wishes: [Wish], repairs: inout [String]) -> [UUID] {
        guard !wishes.isEmpty, let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }),
              project.tracks[harmony].locked != true else { return [] }
        let harmonyID = project.tracks[harmony].id
        let song = project.tracks[harmony].studioSound
        // The distinct instruments, in the order the parts name them.
        var order: [String] = []
        var sections: [String: [UUID]] = [:]
        var resolved: [String: InstrumentEntry] = [:]
        var dropped: Set<String> = []
        for wish in wishes {
            let asked = wish.asked.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !asked.isEmpty, asked.lowercased() != "none" else { continue }
            let key = asked.lowercased()
            if dropped.contains(key) { continue }
            if resolved[key] == nil {
                guard let found = InstrumentCatalog.repair(asked, role: .harmony), !found.entry.isKit else {
                    dropped.insert(key)
                    repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so the track keeps its sound.", comment: "AI repair"), String(asked.prefix(32))))
                    continue
                }
                resolved[key] = found.entry
                if found.repaired, let note = InstrumentRequest.standInNote(forAsked: asked, id: found.entry.id) {
                    if !repairs.contains(note) { repairs.append(note) }
                } else if found.repaired {
                    repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so it used %@.", comment: "AI repair"), String(asked.prefix(32)), found.entry.localizedTitle))
                }
            }
            guard let entry = resolved[key], entry.id != song else { continue }
            if sections[entry.id] == nil { order.append(entry.id) }
            if !(sections[entry.id] ?? []).contains(wish.sectionID) { sections[entry.id, default: []].append(wish.sectionID) }
        }
        guard !order.isEmpty else { return [] }
        // What the chord track plays now, per part (feel, voicing and texture included).
        let compiled = Compiler.written(project).filter { $0.track == harmony }
        var added: [UUID] = []
        for id in order {
            guard let entry = InstrumentCatalog.entry(id), let ids = sections[id] else { continue }
            var placements: [(section: Section, events: [NoteEvent])] = []
            for sectionID in ids {
                guard let section = project.sections.first(where: { $0.id == sectionID }),
                      !(section.backing?.restingTracks ?? []).contains(harmonyID) else { continue }
                let events = Self.events(compiled, in: section)
                if !events.isEmpty { placements.append((section, events)) }
            }
            guard !placements.isEmpty else { continue }
            guard project.tracks.count < trackLimit else {
                repairs.append(String(format: NSLocalizedString("The song has no room for another track, so %@ is not played.", comment: "AI repair"), entry.localizedTitle))
                continue
            }
            var line = project.tracks[harmony]
            line.id = UUID(); line.role = .melody
            line.name = String(format: NSLocalizedString("Chords · %@", comment: "Track name"), entry.localizedTitle)
            line.clips = []
            line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
            line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
            line.studioSound = entry.id; line.synth = nil
            project.tracks.append(line)
            let track = project.tracks.count - 1
            for placement in placements {
                BeatMachine.place(Pattern(length: placement.section.length, notes: placement.events), on: track, section: placement.section, in: &project)
            }
            try? BackingEditor.update(placements.map(\.section.id), in: &project) { backing in
                if !(backing.restingTracks ?? []).contains(harmonyID) { backing.restingTracks = (backing.restingTracks ?? []) + [harmonyID] }
            }
            added.append(line.id)
        }
        return added
    }

    /// What sounds in a part, as the notes of a pattern that lies there.
    static func events(_ notes: [CompiledNote], in section: Section) -> [NoteEvent] {
        let range = section.start..<(section.start + section.length)
        return notes.filter { range.contains($0.tick) }.map { note in
            let start = note.tick - section.start
            return NoteEvent(tick: start, duration: max(1, min(note.duration, section.length - start)), pitch: note.pitch, velocity: note.velocity)
        }
    }
}
