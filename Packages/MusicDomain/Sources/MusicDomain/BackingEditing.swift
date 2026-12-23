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
            let silent = backing.bass == nil
            change(&backing)
            // 84: a part written without a bass (`StyleBand.restBass`) plays it again once it is given a bass style.
            if silent, backing.bass != nil, let resting = backing.restingTracks, let bass = project.tracks.first(where: { $0.role == .bass })?.id,
               !project.tracks.contains(where: { $0.role == .melody && SongEditParser.isBassName($0.name) }) {
                let left = resting.filter { $0 != bass }
                backing.restingTracks = left.isEmpty ? nil : left
            }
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

    /// Puts a ready beat on the drums for the chosen bars; the song keeps its tempo and kit. 61: a
    /// drum track with no kit of its own (no pad samples or edits, no recorded kit) takes the beat's
    /// recorded kit from the catalog (`BeatPreset.recordedKit`: cajón for acoustic, brushes for
    /// jazz…), as the beat machine does; `recordedKit` is off under UI tests (`Build59Launch`).
    /// 64: `wish` is what the request asked for (`RecordedKits.backingWish`): its kit instead of the
    /// beat's, or a drum machine (no recorded kit). The new beat is fitted to the pads of the kit the
    /// track plays, also one the musician chose (a clap to the snare, an open hat to the cajón's
    /// tambourine).
    public static func placeRhythm(_ preset: BeatPreset, at span: BarSpan, in project: inout Project,
                                   recordedKit: Bool = Build59Launch.current.genreInstruments, wish: RecordedKits.Wish? = nil) throws {
        guard project.tracks[1].locked != true else { throw BackingError.drumsLocked }
        let draft = BeatDraft(preset, recordedKits: false)
        let (start, length) = try span.ticks(in: project)
        let loop = min(draft.length, length)
        var pattern = Pattern(length: loop)
        pattern.drums = draft.drumEvents().filter { $0.tick < loop }.map { var copy = $0; copy.id = UUID(); return copy }
        pattern.template = preset.id
        BeatMachine.place(pattern, on: 1, section: Section(name: "", start: start, length: length), in: &project)
        if span.bars == nil || span.bars?.count == (project.sections.first { $0.id == span.sectionID }?.length ?? 0) / barTicks {
            try update([span.sectionID], in: &project) { $0.rhythm = preset.id }
        }
        if recordedKit {
            let kit: String?
            switch wish {
            case .kit(let id)?: kit = id
            case .machine?: kit = nil
            case nil: kit = preset.recordedKit
            }
            RecordedKits.apply(kit, to: &project, fitting: [pattern.id])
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

    /// Writes one chord at a beat of a section for `beats` beats, replacing what it overlaps.
    /// Returns the beat after it (where the next chord goes).
    @discardableResult
    public static func setChord(_ chord: Chord, atBeat beat: Int, beats: Int, sectionID: UUID, in project: inout Project) throws -> Int {
        guard project.tracks[0].locked != true else { throw BackingError.harmonyLocked }
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let start = beat * beatTicks
        guard beats > 0, start >= 0, start < section.length else { throw MusicError.invalidProject }
        let end = min(section.length, start + beats * beatTicks)
        var events: [ChordEvent] = []
        for event in Arrangement.harmony(project, section: section) {
            let eventEnd = event.tick + event.duration
            if eventEnd <= start || event.tick >= end { events.append(event); continue }
            if event.tick < start { var left = event; left.duration = start - event.tick; events.append(left) }
            if eventEnd > end { var right = event; right.tick = end; right.duration = eventEnd - end; events.append(right) }
        }
        events.append(ChordEvent(tick: start, duration: end - start, chord: chord))
        try Arrangement.replaceHarmony(events.sorted { $0.tick < $1.tick }, in: section, project: &project)
        try project.validate()
        return end / beatTicks
    }

    /// Removes the chord that sounds at a beat of a section; the bars stay silent.
    public static func removeChord(atBeat beat: Int, sectionID: UUID, in project: inout Project) throws {
        guard project.tracks[0].locked != true else { throw BackingError.harmonyLocked }
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let tick = beat * beatTicks
        let events = Arrangement.harmony(project, section: section).filter { !($0.tick <= tick && tick < $0.tick + $0.duration) }
        try Arrangement.replaceHarmony(events, in: section, project: &project)
        try project.validate()
    }

    /// Chords of a section with the beat each starts on, including silent gaps as nil chords.
    public static func chordTimeline(_ project: Project, sectionID: UUID) -> [(beat: Int, beats: Int, chord: Chord?)] {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return [] }
        var result: [(beat: Int, beats: Int, chord: Chord?)] = []
        var cursor = 0
        for event in Arrangement.harmony(project, section: section) {
            if event.tick > cursor { result.append((cursor / beatTicks, (event.tick - cursor) / beatTicks, nil)) }
            result.append((event.tick / beatTicks, max(1, event.duration / beatTicks), event.chord))
            cursor = max(cursor, event.tick + event.duration)
        }
        if cursor < section.length { result.append((cursor / beatTicks, (section.length - cursor) / beatTicks, nil)) }
        return result.filter { $0.beats > 0 }
    }

    /// Total beats of the slots against the section's beats.
    public static func beats(_ slots: [ChordSlot]) -> Int { slots.reduce(0) { $0 + $1.beats } }

    // MARK: Repeat the first bar

    /// Tracks whose first `bars` bars of the section have something while the rest is empty.
    public static func firstBarOnlyTracks(_ project: Project, sectionID: UUID, bars: Int = 1) -> [Int] {
        guard let section = project.sections.first(where: { $0.id == sectionID }), section.length >= barTicks else { return [] }
        let edge = bars * barTicks
        return project.tracks.indices.filter { index in
            let track = project.tracks[index]
            guard track.role != .bass, track.locked != true else { return false }
            let content = Arrangement.materialize(project, track: track, section: section)
            let first = content.chords.contains { $0.tick < barTicks } || content.drums.contains { $0.tick < barTicks } || (content.notes ?? []).contains { $0.tick < barTicks }
            // A chord or note that sounds past the edge (a held 4-bar chord) is later content too.
            let later = content.chords.contains { $0.tick + $0.duration > edge } || content.drums.contains { $0.tick >= edge }
                || (content.notes ?? []).contains { $0.tick + $0.duration > edge + barTicks / 8 }
            return first && (!later || section.length <= edge)
        }
    }

    /// How many leading bars (1, 2 or 4) hold all of a part's music while the part is longer;
    /// nil when the part is already filled or empty.
    public static func leadingBars(_ project: Project, sectionID: UUID) -> Int? {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return nil }
        let bars = section.length / barTicks
        for count in [1, 2, 4] where count < bars {
            let tracks = firstBarOnlyTracks(project, sectionID: sectionID, bars: count)
            if !tracks.isEmpty && project.tracks.indices.allSatisfy({ index in
                tracks.contains(index) || project.tracks[index].role == .bass || isEmpty(project, track: index, section: section)
            }) { return count }
        }
        return nil
    }

    /// A pattern repeated end to end to `length` ticks, as independent events.
    static func unrolled(_ pattern: Pattern, to length: Int) -> Pattern {
        var result = Pattern(length: length)
        result.template = pattern.template
        var offset = 0
        while offset < length {
            for event in pattern.chords where offset + event.tick < length {
                var copy = event; copy.id = UUID(); copy.tick += offset; copy.duration = min(copy.duration, length - copy.tick); result.chords.append(copy)
            }
            for event in pattern.drums where offset + event.tick < length {
                var copy = event; copy.id = UUID(); copy.tick += offset; result.drums.append(copy)
            }
            for event in pattern.notes ?? [] where offset + event.tick < length {
                var copy = event; copy.id = UUID(); copy.tick += offset; copy.duration = min(copy.duration, length - copy.tick); result.notes?.append(copy)
            }
            offset += max(1, pattern.length)
        }
        return result
    }

    static func isEmpty(_ project: Project, track: Int, section: Section) -> Bool {
        let content = Arrangement.materialize(project, track: project.tracks[track], section: section)
        return content.chords.isEmpty && content.drums.isEmpty && (content.notes ?? []).isEmpty
    }

    /// Repeats the first bar of the section to `bars` bars on every track that has only that
    /// bar, growing the section when it is shorter. Returns the number of tracks filled.
    @discardableResult
    public static func repeatFirstBar(sectionID: UUID, toBars bars: Int, in project: inout Project) throws -> Int {
        try repeatBars(sectionID: sectionID, source: 1, toBars: bars, in: &project)
    }

    /// Repeats the first `source` bars of the section to `bars` bars (growing the section when
    /// shorter) on every track that has music only there. Returns the number of tracks filled.
    @discardableResult
    public static func repeatBars(sectionID: UUID, source: Int, toBars bars: Int, in project: inout Project) throws -> Int {
        guard (1...16).contains(source), (source + 1...64).contains(bars) else { throw MusicError.invalidProject }
        let tracks = firstBarOnlyTracks(project, sectionID: sectionID, bars: source)
        guard !tracks.isEmpty, let before = project.sections.first(where: { $0.id == sectionID }) else { throw BackingError.noFirstBar }
        let loop = source * barTicks
        var firstBars: [Int: Pattern] = [:]
        for index in tracks {
            var bar = Arrangement.materialize(project, track: project.tracks[index], section: Section(name: "", start: before.start, length: min(loop, before.length)))
            bar.length = loop
            bar.chords = bar.chords.map { var copy = $0; copy.duration = min(copy.duration, loop - copy.tick); return copy }
            bar.notes = bar.notes?.map { var copy = $0; copy.duration = min(copy.duration, loop - copy.tick); return copy }
            firstBars[index] = bar
        }
        if before.length < bars * barTicks {
            guard project.length + bars * barTicks - before.length <= 64 * barTicks else { throw BackingError.tooLong }
            project = try Arrangement.resized(project, sectionID: sectionID, bars: bars)
        }
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let span = Section(name: "", start: section.start, length: min(section.length, bars * barTicks))
        for (index, bar) in firstBars {
            // Written out bar by bar, so a later edit of one bar changes only that bar.
            BeatMachine.place(unrolled(bar, to: span.length), on: index, section: span, in: &project)
        }
        project.removeUnusedPatterns()
        try project.validate()
        return tracks.count
    }

    /// Repeats the selected bars `times` times in a row on every track that has music there
    /// (what follows is replaced, up to the song's end). Returns the bars written.
    @discardableResult
    public static func repeatRange(startBar: Int, bars: Int, times: Int, in project: inout Project) throws -> Int {
        let songBars = project.length / barTicks
        guard bars > 0, times > 1, startBar >= 0, startBar + bars <= songBars else { throw MusicError.invalidProject }
        let source = Section(name: "", start: startBar * barTicks, length: bars * barTicks)
        let total = min(songBars - startBar, bars * times)
        guard total > bars else { throw BackingError.tooLong }
        var filled = 0
        let target = Section(name: "", start: source.start + source.length, length: (total - bars) * barTicks)
        for index in project.tracks.indices where project.tracks[index].role != .bass && project.tracks[index].locked != true {
            let pattern = Arrangement.materialize(project, track: project.tracks[index], section: source)
            guard !pattern.chords.isEmpty || !pattern.drums.isEmpty || !(pattern.notes ?? []).isEmpty else { continue }
            // A melody you already wrote further on is never overwritten.
            if project.tracks[index].role == .melody, !(Arrangement.materialize(project, track: project.tracks[index], section: target).notes ?? []).isEmpty { continue }
            BeatMachine.place(unrolled(pattern, to: total * barTicks), on: index, section: Section(name: "", start: source.start, length: total * barTicks), in: &project)
            filled += 1
        }
        guard filled > 0 else { throw BackingError.noFirstBar }
        project.removeUnusedPatterns()
        try project.validate()
        return total
    }

    /// True when the part's drums include hits you played or programmed (not only templates).
    public static func hasHandMadeDrums(_ project: Project, sectionID: UUID) -> Bool {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return false }
        let end = section.start + section.length
        return project.tracks[1].clips.contains { clip in
            guard clip.start < end, clip.start + clip.length > section.start, clip.muted != true,
                  let pattern = project.patterns.first(where: { $0.id == clip.patternID }) else { return false }
            return !pattern.drums.isEmpty && pattern.template == nil
        }
    }

    /// 65: Takes every drum hit out of a part (clips crossing it are split), for a request that
    /// leaves the drums out. Returns whether drums you played or programmed were among them; nothing
    /// changes on a locked drum track.
    @discardableResult
    static func removeDrums(sectionID: UUID, in project: inout Project) -> (removed: Bool, handMade: Bool) {
        guard project.tracks.count > 1, project.tracks[1].locked != true,
              let section = project.sections.first(where: { $0.id == sectionID }) else { return (false, false) }
        let end = section.start + section.length
        let inside = project.tracks[1].clips.compactMap { clip in
            clip.start < end && clip.start + clip.length > section.start ? project.patterns.first { $0.id == clip.patternID } : nil
        }.filter { !$0.drums.isEmpty || !($0.drumTakes ?? []).isEmpty }
        guard !inside.isEmpty else { return (false, false) }
        let handMade = hasHandMadeDrums(project, sectionID: sectionID)
        ArrangementDynamics.clear(track: 1, section: section, in: &project)
        if let index = project.sections.firstIndex(where: { $0.id == sectionID }) {
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.rhythm = nil
            project.sections[index].backing = backing.stored
        }
        return (true, handMade)
    }

    // MARK: Split a part

    /// Splits a part at a bar inside it; both halves keep the music, colour and backing.
    @discardableResult
    public static func split(sectionID: UUID, atBar bar: Int, secondName: String, in project: inout Project) throws -> UUID {
        guard let index = project.sections.firstIndex(where: { $0.id == sectionID }) else { throw MusicError.invalidProject }
        let section = project.sections[index]
        guard bar > 0, bar < section.length / barTicks, project.sections.count < maximumSections else { throw MusicError.limit }
        var second = Section(name: String(secondName.prefix(120)), start: section.start + bar * barTicks, length: section.length - bar * barTicks)
        second.color = section.color; second.backing = section.backing; second.transpose = section.transpose; second.filterSweep = section.filterSweep
        project.sections[index].length = bar * barTicks
        project.sections.insert(second, at: index + 1)
        try project.validate()
        return second.id
    }

    // MARK: Next part

    public struct NextPart: Equatable, Sendable {
        /// How the new part relates to the finished one.
        public enum Variant: String, Equatable, Sendable {
            /// The source's chords from its lift chord, denser.
            case lift
            /// New chords for the key (a chorus that is not the verse again), denser.
            case newChords
            /// A contrasting bridge: half as long, calmer, a soft pad.
            case bridge
        }
        /// The finished part the suggestion follows.
        public var sourceID: UUID
        /// English name of the part to make ("Chorus", "Verse 2", "Bridge"…).
        public var name: String
        public var energy: SectionEnergy
        public var variant: Variant = .lift
        public init(sourceID: UUID, name: String, energy: SectionEnergy, variant: Variant = .lift) {
            self.sourceID = sourceID; self.name = name; self.energy = energy; self.variant = variant
        }
        /// The same suggestion as another variant (name and energy follow it).
        public func with(_ variant: Variant) -> NextPart {
            switch variant {
            case .lift: NextPart(sourceID: sourceID, name: name, energy: energy, variant: .lift)
            case .newChords: NextPart(sourceID: sourceID, name: name == "Bridge" || name == "Outro" ? "Chorus" : name, energy: .dense, variant: .newChords)
            case .bridge: NextPart(sourceID: sourceID, name: "Bridge", energy: .calm, variant: .bridge)
            }
        }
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
            let hasBridge = names.contains { $0.contains("bridge") || $0.contains("бридж") }
            return NextPart(sourceID: sectionID, name: hasBridge ? "Outro" : "Bridge", energy: .calm)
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
            // (callers with a scale pass chords already fitted by ScaleChords)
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
        var created = project.sections[index + 1]
        if next.variant == .bridge, source.length >= 4 * barTicks {
            project = try Arrangement.resized(project, sectionID: created.id, bars: max(2, source.length / barTicks / 2))
            created = project.sections[index + 1]
        }
        if project.tracks[0].locked != true {
            let diatonic = (0..<7).map { ScaleChords.degree($0, in: project) }
            // Four chords across the part (a bar each in short parts, longer in long ones).
            let beats = max(4, (created.length / barTicks * 4) / 4)
            let chords: [ChordSlot]
            switch next.variant {
            case .lift: chords = slots.isEmpty ? [] : liftedChords(slots, keyRoot: project.keyRoot, minor: project.minor)
            case .newChords:
                // IV V vi I (or VI VII i i), started elsewhere when the verse already opens there.
                var degrees = project.minor ? [5, 6, 0, 0] : [3, 4, 5, 0]
                if let first = slots.first?.chord.root, diatonic[degrees[0]].root == first { degrees = project.minor ? [3, 6, 0, 0] : [5, 3, 4, 0] }
                chords = degrees.map { ChordSlot(diatonic[$0], beats: beats) }
            case .bridge:
                let degrees = project.minor ? [3, 5, 2, 6] : [5, 3, 0, 4]
                chords = degrees.map { ChordSlot(diatonic[$0], beats: beats) }
            }
            if !chords.isEmpty { try writeChords(chords, sectionID: created.id, fill: true, in: &project) }
        }
        project.sections[index + 1].color = source.color
        var backing = source.backing ?? SectionBacking()
        backing.energy = next.energy == .normal ? nil : next.energy
        if next.variant == .bridge { backing.texture = .pad; backing.bass = .held }
        else if next.energy == .dense, (backing.texture ?? .sustain) == .sustain || backing.texture == .pad { backing.texture = .pulse }
        project.sections[index + 1].backing = backing.stored
        try project.validate()
        return created.id
    }
}
