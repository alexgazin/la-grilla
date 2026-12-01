import Foundation

/// 56 · Building a backing from ready templates: a rhythm for the needed bars, chords by
/// bars (½, 1, 2 or 4 bars each), bass and texture per section, a calmer or denser version,
/// repeating the first bar, and making the next part. Every function is one edit.
public enum BackingEditor {
    public enum BackingError: Error, LocalizedError, Equatable {
        case harmonyLocked, drumsLocked, noFirstBar, noChords, tooLong
        public var errorDescription: String? {
            let key = switch self {
            case .harmonyLocked: "The chords track is locked. Unlock it in the mixer to change the chords."
            case .drumsLocked: "The drums track is locked. Unlock it in the mixer to put a new beat there."
            case .noFirstBar: "Fill the first bar of this part first."
            case .noChords: "Add at least one chord."
            case .tooLong: "The song can be at most 64 bars long."
            }
            return NSLocalizedString(key, comment: "Backing")
        }
    }

    // MARK: Section choices

    /// Changes the backing of the given sections (texture, bass, calm/dense, rhythm label).
    public static func update(_ sectionIDs: [UUID], in project: inout Project, _ change: (inout SectionBacking) -> Void) throws {
        guard !sectionIDs.isEmpty else { throw MusicError.invalidProject }
        for id in sectionIDs {
            guard let index = project.sections.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
            var backing = project.sections[index].backing ?? SectionBacking()
            change(&backing)
            project.sections[index].backing = backing.stored
        }
        // A bass style needs the bass track that follows the chords.
        if project.sections.contains(where: { $0.backing?.bass != nil }), !project.tracks.contains(where: { $0.role == .bass }) {
            guard project.tracks.count < 8 else { throw MusicError.trackLimit }
            var bass = Track(role: .bass); bass.gain = -9
            project.tracks.append(bass)
        }
    }

    // MARK: Rhythm

    /// The bars a rhythm goes to: a whole section or some of its bars.
    public struct BarSpan: Equatable, Sendable {
        public var sectionID: UUID
        /// First bar inside the section (0-based) and how many bars; nil = the whole section.
        public var bars: Range<Int>?
        public init(sectionID: UUID, bars: Range<Int>? = nil) { self.sectionID = sectionID; self.bars = bars }

        func ticks(in project: Project) throws -> (start: Int, length: Int) {
            guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
            guard let bars else { return (section.start, section.length) }
            let count = section.length / barTicks
            guard bars.lowerBound >= 0, bars.upperBound <= count, !bars.isEmpty else { throw MusicError.invalidProject }
            return (section.start + bars.lowerBound * barTicks, bars.count * barTicks)
        }
    }

    /// Puts a ready beat on the drums for the chosen bars; the song keeps its tempo and kit.
    public static func placeRhythm(_ preset: BeatPreset, at span: BarSpan, in project: inout Project) throws {
        guard project.tracks[1].locked != true else { throw BackingError.drumsLocked }
        let draft = BeatDraft(preset)
        let (start, length) = try span.ticks(in: project)
        let loop = min(draft.length, length)
        var pattern = Pattern(length: loop)
        pattern.drums = draft.drumEvents().filter { $0.tick < loop }.map { var copy = $0; copy.id = UUID(); return copy }
        BeatMachine.place(pattern, on: 1, section: Section(name: "", start: start, length: length), in: &project)
        if span.bars == nil || span.bars?.count == (project.sections.first { $0.id == span.sectionID }?.length ?? 0) / barTicks {
            try update([span.sectionID], in: &project) { $0.rhythm = preset.id }
        }
        project.removeUnusedPatterns()
        try project.validate()
    }

    /// Rhythm templates grouped for the table, with the genres in library order.
    public static func rhythmTable(matching text: String = "") -> [(genre: BeatPreset.Genre, presets: [BeatPreset])] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return BeatPreset.Genre.allCases.compactMap { genre in
            let presets = BeatPreset.library.filter { $0.genre == genre && (query.isEmpty || $0.title.lowercased().contains(query) || genre.title.lowercased().contains(query) || String($0.bpm).hasPrefix(query)) }
            return presets.isEmpty ? nil : (genre, presets)
        }
    }

    // MARK: Chords by bars

    /// One chord and how many beats it lasts (4 beats = 1 bar).
    public struct ChordSlot: Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var chord: Chord
        public var beats: Int
        public init(_ chord: Chord, beats: Int = 4) { self.chord = chord; self.beats = beats }
        public static func == (a: ChordSlot, b: ChordSlot) -> Bool { a.chord == b.chord && a.beats == b.beats }
    }
    /// Quick lengths offered next to each chord, in beats: ½, 1, 2 and 4 bars.
    public static let quickBeats = [2, 4, 8, 16]
    static let beatTicks = barTicks / 4

    /// The chords of a section as slots; gaps become the previous chord's length.
    public static func chordSlots(_ project: Project, sectionID: UUID) -> [ChordSlot] {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return [] }
        let events = Arrangement.harmony(project, section: section)
        return events.enumerated().map { index, event in
            let end = index + 1 < events.count ? events[index + 1].tick : max(event.tick + event.duration, event.tick)
            return ChordSlot(event.chord, beats: max(1, Int((Double(end - event.tick) / Double(beatTicks)).rounded())))
        }
    }

    /// Writes chords into a section, each for its beats. `fill` repeats the progression to the
    /// end of the section; otherwise the rest stays silent. Extra beats are cut at the end.
    public static func writeChords(_ slots: [ChordSlot], sectionID: UUID, fill: Bool, in project: inout Project) throws {
        guard project.tracks[0].locked != true else { throw BackingError.harmonyLocked }
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let usable = slots.filter { $0.beats > 0 }
        guard !usable.isEmpty else { throw BackingError.noChords }
        let source = Arrangement.harmony(project, section: section)
        var events: [ChordEvent] = []
        var tick = 0, index = 0
        while tick < section.length {
            let slot = usable[index % usable.count]
            let duration = min(slot.beats * beatTicks, section.length - tick)
            var chord = slot.chord
            if let kept = source.first(where: { $0.tick == tick && $0.chord.root == chord.root && $0.chord.quality == chord.quality }) { chord = kept.chord }
            events.append(ChordEvent(tick: tick, duration: duration, chord: chord))
            tick += duration; index += 1
            if !fill && index >= usable.count { break }
            guard events.count < 256 else { break }
        }
        try Arrangement.replaceHarmony(events, in: section, project: &project)
        try project.validate()
    }

    /// Total beats of the slots against the section's beats.
    public static func beats(_ slots: [ChordSlot]) -> Int { slots.reduce(0) { $0 + $1.beats } }

    // MARK: Repeat the first bar

    /// Tracks whose first bar of the section has something while the rest of the section is empty.
    public static func firstBarOnlyTracks(_ project: Project, sectionID: UUID) -> [Int] {
        guard let section = project.sections.first(where: { $0.id == sectionID }), section.length >= barTicks else { return [] }
        return project.tracks.indices.filter { index in
            let track = project.tracks[index]
            guard track.role != .bass, track.locked != true else { return false }
            let content = Arrangement.materialize(project, track: track, section: section)
            let first = content.chords.contains { $0.tick < barTicks } || content.drums.contains { $0.tick < barTicks } || (content.notes ?? []).contains { $0.tick < barTicks }
            let later = content.chords.contains { $0.tick >= barTicks } || content.drums.contains { $0.tick >= barTicks } || (content.notes ?? []).contains { $0.tick >= barTicks }
            return first && (!later || section.length == barTicks)
        }
    }

    /// Repeats the first bar of the section to `bars` bars on every track that has only that
    /// bar, growing the section when it is shorter. Returns the number of tracks filled.
    @discardableResult
    public static func repeatFirstBar(sectionID: UUID, toBars bars: Int, in project: inout Project) throws -> Int {
        guard (2...64).contains(bars) else { throw MusicError.invalidProject }
        let tracks = firstBarOnlyTracks(project, sectionID: sectionID)
        guard !tracks.isEmpty, let before = project.sections.first(where: { $0.id == sectionID }) else { throw BackingError.noFirstBar }
        var firstBars: [Int: Pattern] = [:]
        for index in tracks {
            var bar = Arrangement.materialize(project, track: project.tracks[index], section: Section(name: "", start: before.start, length: barTicks))
            bar.length = barTicks
            bar.chords = bar.chords.map { var copy = $0; copy.duration = min(copy.duration, barTicks - copy.tick); return copy }
            bar.notes = bar.notes?.map { var copy = $0; copy.duration = min(copy.duration, barTicks - copy.tick); return copy }
            firstBars[index] = bar
        }
        if before.length < bars * barTicks {
            guard project.length + bars * barTicks - before.length <= 64 * barTicks else { throw BackingError.tooLong }
            project = try Arrangement.resized(project, sectionID: sectionID, bars: bars)
        }
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let span = Section(name: "", start: section.start, length: min(section.length, bars * barTicks))
        for (index, bar) in firstBars {
            var pattern = bar; pattern.id = UUID()
            BeatMachine.place(pattern, on: index, section: span, in: &project)
        }
        project.removeUnusedPatterns()
        try project.validate()
        return tracks.count
    }

    // MARK: Next part

    public struct NextPart: Equatable, Sendable {
        /// The finished part the suggestion follows.
        public var sourceID: UUID
        /// English name of the part to make ("Chorus", "Verse 2", "Bridge"…).
        public var name: String
        public var energy: SectionEnergy
    }

    /// A part counts as finished when chords cover all its bars and the drums play.
    public static func isFinished(_ project: Project, sectionID: UUID) -> Bool {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return false }
        let chords = Arrangement.harmony(project, section: section)
        let covered = chords.reduce(0) { $0 + $1.duration }
        let drums = Arrangement.materialize(project, track: project.tracks[1], section: section).drums
        return covered >= section.length - barTicks / 2 && !drums.isEmpty
    }

    /// What to make after a finished part, when it is the last part of the song.
    public static func nextPart(_ project: Project, after sectionID: UUID) -> NextPart? {
        guard let index = project.sections.firstIndex(where: { $0.id == sectionID }), index == project.sections.count - 1,
              isFinished(project, sectionID: sectionID), project.sections.count < maximumSections,
              project.length + project.sections[index].length <= 64 * barTicks else { return nil }
        let name = project.sections[index].name.lowercased()
        let names = Set(project.sections.map { $0.name.lowercased() })
        if name.contains("chorus") || name.contains("припев") {
            return NextPart(sourceID: sectionID, name: names.contains("bridge") ? "Outro" : "Bridge", energy: .calm)
        }
        if name.contains("bridge") || name.contains("бридж") { return NextPart(sourceID: sectionID, name: "Chorus", energy: .dense) }
        if name.contains("intro") || name.contains("вступ") { return NextPart(sourceID: sectionID, name: "Verse", energy: .normal) }
        if name.contains("outro") || name.contains("конц") { return nil }
        return NextPart(sourceID: sectionID, name: "Chorus", energy: .dense)
    }

    /// The source's chords started from its lift chord (IV, vi or the second chord), so the
    /// new part sounds related but different.
    public static func liftedChords(_ slots: [ChordSlot], keyRoot: Int, minor: Bool) -> [ChordSlot] {
        let distinct = Set(slots.map { "\($0.chord.root)-\($0.chord.quality.rawValue)" })
        guard distinct.count > 1 else {
            let diatonic = SongFormBrief.diatonic(keyRoot: keyRoot, minor: minor)
            let degrees = minor ? [5, 2, 6, 4] : [3, 4, 0, 5]   // VI III VII v · IV V I vi
            return degrees.map { ChordSlot(diatonic[$0], beats: slots.first?.beats ?? 4) }
        }
        let fourth = (keyRoot + 5) % 12, sixth = (keyRoot + (minor ? 8 : 9)) % 12
        let start = slots.firstIndex { $0.chord.root == fourth } ?? slots.firstIndex { $0.chord.root == sixth } ?? 1
        return Array(slots[start...] + slots[..<start])
    }

    /// Makes the suggested part right after the source: the same bars and beat, the lifted
    /// chords and a calmer or denser version. Returns the new section's id.
    @discardableResult
    public static func makeNextPart(_ next: NextPart, localizedName: String, in project: inout Project) throws -> UUID {
        guard let index = project.sections.firstIndex(where: { $0.id == next.sourceID }) else { throw MusicError.invalidProject }
        let source = project.sections[index]
        let slots = chordSlots(project, sectionID: source.id)
        try SectionEditing.duplicate(source.id, name: localizedName, in: &project)
        let created = project.sections[index + 1]
        if !slots.isEmpty, project.tracks[0].locked != true {
            try writeChords(liftedChords(slots, keyRoot: project.keyRoot, minor: project.minor), sectionID: created.id, fill: true, in: &project)
        }
        project.sections[index + 1].color = source.color
        var backing = source.backing ?? SectionBacking()
        backing.energy = next.energy == .normal ? nil : next.energy
        project.sections[index + 1].backing = backing.stored
        try project.validate()
        return created.id
    }
}
