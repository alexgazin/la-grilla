import Foundation

// MARK: - 69 · Backing mode: the musician plays live over the song
//
// For a player like Andrey (handpan) at rehearsals and gigs: the musician's own form, key and tempo, a minus-one
// part, a click in the ear and hands-free control. Everything here is a value applied to a copy of the song at
// playback (`Session.backing`, beside the practice overlay) and in the backing export; the saved song changes only
// when the musician saves a preset (`Project.backingPresets`).
//
// Decisions
// - Tempo: the parts play at bpm × percent. Recorded audio (audio clips, a frozen plug-in sound) keeps its own speed
//   (`AudioClip.offset`/`duration` are seconds), so a song with recorded audio is refused anything but 100 %.
// - Key: chords, the bass and melody notes move (`MusicalEditing.transpose` on the copy); drums stay. A song in a
//   handpan layout (`Project.instrumentPitches`) is refused any shift: the handpan's notes are fixed, and a backing
//   in another key would no longer fit the instrument the musician is holding (we refuse rather than search for
//   shifts that happen to map into the layout). Recorded audio is refused too (no pitch shift), and a shift that
//   would move a note outside MIDI 0…127 is refused.
// - My part: the tracks in `mine` are muted or 15 dB down (`PracticeOverlay.quietDB`), through `PracticeOverlay`.
// - Click: a generated track (`ClickTrack`) playing the metronome's own pitches, so the live kernel needs nothing
//   new; count-in bars are prepended to the timeline (a "Count-in" part) and everything after it moves by the same
//   number of bars. A song with 8 tracks has no room for it: the click is refused (`clickNeedsFreeTrack`) and the
//   app falls back to the studio metronome while playing.
// - Ear split: every part hard left, the click hard right, dry (no room, echo or stereo width), so nothing of the
//   mix reaches the click ear. The export renders the split file from a mono fold-down of the full mix instead.

/// The click of backing mode: level, accent, sound (the metronome's three), count-in bars and the in-ear split.
public struct ClickSetup: Codable, Equatable, Hashable, Sendable {
    /// dB on the click track (−24…6, as the metronome).
    public var levelDB: Double
    /// The first beat of every bar plays the higher click.
    public var accent: Bool
    public var sound: MetronomeSettings.Sound
    /// Bars of click before the song: 0, 1 or 2.
    public var countInBars: Int
    /// The mix in the left ear (mono) and the click in the right, for in-ear monitors.
    public var split: Bool

    public static let levelRange = -24.0...6.0
    public static let countInChoices = [0, 1, 2]

    public init(levelDB: Double = -6, accent: Bool = true, sound: MetronomeSettings.Sound = .beep, countInBars: Int = 1, split: Bool = false) {
        self.levelDB = min(Self.levelRange.upperBound, max(Self.levelRange.lowerBound, levelDB.isFinite ? levelDB : -6))
        self.accent = accent; self.sound = sound
        self.countInBars = min(2, max(0, countInBars)); self.split = split
    }

    public func validate() throws {
        guard levelDB.isFinite, Self.levelRange.contains(levelDB), Self.countInChoices.contains(countInBars) else { throw MusicError.invalidProject }
    }
}

/// "My part": off or quiet (−15 dB, the practice overlay's "Quiet").
public enum BackingPartLevel: String, Codable, CaseIterable, Sendable {
    case off, quiet
    public var practice: PracticeLevel { self == .off ? .off : .quiet }
}

/// Why a part of a backing setup does not play as asked. The English text is the key in the BackingTrack table.
public enum BackingRefusal: String, Codable, CaseIterable, Sendable {
    case tempoWithRecordedAudio, tempoOutOfRange, keyOnHandpan, keyWithRecordedAudio, keyOutOfRange, clickNeedsFreeTrack, countInTooLong

    public var message: String {
        switch self {
        case .tempoWithRecordedAudio: "Recorded audio keeps its own speed, so this song plays at 100% tempo."
        case .tempoOutOfRange: "That tempo is outside 40–240 BPM."
        case .keyOnHandpan: "A handpan's notes are fixed, so this song stays in its key."
        case .keyWithRecordedAudio: "Recorded audio keeps its own pitch, so this song stays in its key."
        case .keyOutOfRange: "In that key a note would leave the MIDI range."
        case .clickNeedsFreeTrack: "The song has 8 tracks, so the click comes from the studio metronome and is not in exports."
        case .countInTooLong: "The song is too long for a count-in."
        }
    }
}

/// 69 · How the song plays tonight: tempo, key, my part, the click and the part to vamp. Non-destructive.
public struct BackingSetup: Codable, Equatable, Hashable, Sendable {
    /// 50…150; the song plays at bpm × percent / 100.
    public var tempoPercent: Int
    /// −12…+12 semitones for chords, bass and melody; drums stay.
    public var semitones: Int
    /// My parts: MIDI tracks or audio tracks (stem lanes), played `mineLevel`.
    public var mine: Set<UUID>
    public var mineLevel: BackingPartLevel
    /// Nil = no click.
    public var click: ClickSetup?
    /// The part to vamp (loop); nil = the song plays through.
    public var loopSection: UUID?

    public static let tempoRange = 50...150
    public static let tempoStep = 5
    public static let semitoneRange = -12...12

    public init(tempoPercent: Int = 100, semitones: Int = 0, mine: Set<UUID> = [], mineLevel: BackingPartLevel = .off,
                click: ClickSetup? = nil, loopSection: UUID? = nil) {
        self.tempoPercent = min(Self.tempoRange.upperBound, max(Self.tempoRange.lowerBound, tempoPercent))
        self.semitones = min(Self.semitoneRange.upperBound, max(Self.semitoneRange.lowerBound, semitones))
        self.mine = mine; self.mineLevel = mineLevel; self.click = click; self.loopSection = loopSection
    }

    /// True when the setup plays the song exactly as it is.
    public var isNeutral: Bool { tempoPercent == 100 && semitones == 0 && mine.isEmpty && click == nil && loopSection == nil }

    public func validate() throws {
        guard Self.tempoRange.contains(tempoPercent), Self.semitoneRange.contains(semitones), mine.count <= 64 else { throw MusicError.invalidProject }
        try click?.validate()
    }

    /// Tempo − / + in 5 % steps, kept inside 50…150.
    public func steppingTempo(by steps: Int) -> BackingSetup {
        var next = self
        next.tempoPercent = min(Self.tempoRange.upperBound, max(Self.tempoRange.lowerBound, tempoPercent + steps * Self.tempoStep))
        return next
    }

    /// Key − / + in semitones, kept inside −12…12.
    public func steppingKey(by steps: Int) -> BackingSetup {
        var next = self
        next.semitones = min(Self.semitoneRange.upperBound, max(Self.semitoneRange.lowerBound, semitones + steps))
        return next
    }

    /// The id of the prepended count-in part in a played song.
    public static let countInSectionID = UUID(uuidString: "C0C0C000-6900-4000-8000-000000000069")!
    /// Its name (the app shows it localized).
    public static let countInSectionName = "Count-in"

    // MARK: Playing

    /// The song as it should sound: the overlay of my part, the tempo and key, the click (count-in bars first, every
    /// part, marker and clip moved by the same bars). Parts of the setup that are refused play as in the song. The
    /// saved song is a value and is never changed.
    public func playing(_ project: Project) -> Project { resolve(project).played }

    /// What `playing` makes, with what was refused and where things landed.
    public func resolve(_ project: Project, includeClick: Bool = true) -> BackingResolution {
        var refusals: [BackingRefusal] = []
        var played = project

        // Key first: `MusicalEditing.transpose` checks the whole song as saved.
        if semitones != 0 {
            if project.instrumentPitches != nil { refusals.append(.keyOnHandpan) }
            else if project.hasRecordedAudio { refusals.append(.keyWithRecordedAudio) }
            else {
                do { played = try MusicalEditing.transpose(project, semitones: semitones).candidate }
                catch { refusals.append(.keyOutOfRange) }
            }
        }
        if tempoPercent != 100 {
            let bpm = project.bpm * Double(tempoPercent) / 100
            if project.hasRecordedAudio { refusals.append(.tempoWithRecordedAudio) }
            else if !(40...240).contains(bpm) { refusals.append(.tempoOutOfRange) }
            else { played.bpm = bpm }
        }

        // My part, through the practice overlay (the same −15 dB "Quiet").
        if !mine.isEmpty {
            let change: Double? = mineLevel == .off ? nil : PracticeOverlay.quietDB
            var overlay = PracticeOverlay()
            for id in mine {
                if played.tracks.contains(where: { $0.id == id }) { overlay.tracks[id] = change }
                if (played.audioTracks ?? []).contains(where: { $0.id == id }) { overlay.audioTracks[id] = change }
            }
            played = overlay.applied(to: played)
        }

        var countIn = 0
        var clickPlaced = false
        if let click {
            if click.split { Self.splitEars(&played) }
            if click.countInBars > 0 {
                if let shifted = Self.prependingCountIn(played, bars: click.countInBars) { played = shifted; countIn = click.countInBars }
                else { refusals.append(.countInTooLong) }
            }
            if played.tracks.count < 8, played.patterns.count < 128 {
                if includeClick { ClickTrack.add(click, to: &played); clickPlaced = true }
            } else { refusals.append(.clickNeedsFreeTrack) }
        }
        played.normalizeSchema()

        let loop = loopSection.flatMap { id in played.sections.first { $0.id == id } }.map { $0.start..<($0.start + $0.length) }
        return BackingResolution(played: played, refusals: refusals, countInTicks: countIn * barTicks, clickPlaced: clickPlaced, loop: loop)
    }

    /// The refusals alone (what the screen explains under the controls).
    public func refusals(for project: Project) -> [BackingRefusal] { resolve(project, includeClick: false).refusals }

    /// Every part hard left, dry; the click (added later) hard right.
    static func splitEars(_ project: inout Project) {
        for index in project.tracks.indices {
            project.tracks[index].pan = -1
            project.tracks[index].dynamics?.reverbSend = 0
            project.tracks[index].automation?.removeAll { $0.parameter == .pan }
            if project.tracks[index].automation?.isEmpty == true { project.tracks[index].automation = nil }
        }
        for index in (project.audioTracks ?? []).indices {
            project.audioTracks![index].pan = -1
            project.audioTracks![index].sends = nil
            for clip in project.audioTracks![index].clips.indices { project.audioTracks![index].clips[clip].pan = nil }
        }
        project.studioMix = nil
        if var fx = project.masterFX { fx.delayWet = 0; fx.space = nil; project.masterFX = fx }
        if var mastering = project.mastering { mastering.width = 1; mastering.bassMono = false; project.mastering = mastering }
    }

    /// The song with `bars` bars before it: a "Count-in" part (or a longer first part when the song already has 16),
    /// and every clip, marker, automation point, comp and harmony line moved by the same ticks. Nil when the song
    /// would grow past the longest song.
    static func prependingCountIn(_ project: Project, bars: Int) -> Project? {
        let shift = bars * barTicks
        guard bars > 0, project.length + shift <= songTickLimit else { return nil }
        var song = project
        for track in song.tracks.indices {
            for clip in song.tracks[track].clips.indices { song.tracks[track].clips[clip].start += shift }
            for lane in (song.tracks[track].automation ?? []).indices {
                for point in song.tracks[track].automation![lane].points.indices { song.tracks[track].automation![lane].points[point].tick += shift }
            }
        }
        for track in (song.audioTracks ?? []).indices {
            for clip in song.audioTracks![track].clips.indices { song.audioTracks![track].clips[clip].start += shift }
            for group in (song.audioTracks![track].takeGroups ?? []).indices {
                song.audioTracks![track].takeGroups![group].start += shift
                for segment in song.audioTracks![track].takeGroups![group].comp.indices {
                    song.audioTracks![track].takeGroups![group].comp[segment].start += shift
                    song.audioTracks![track].takeGroups![group].comp[segment].end += shift
                }
            }
            for line in (song.audioTracks![track].harmonies ?? []).indices {
                for note in song.audioTracks![track].harmonies![line].notes.indices { song.audioTracks![track].harmonies![line].notes[note].tick += shift }
            }
        }
        if song.markers != nil { for index in song.markers!.indices { song.markers![index].tick += shift } }
        if song.sections.count < maximumSections {
            var countIn = Section(name: countInSectionName, start: 0, length: shift)
            countIn.id = countInSectionID
            song.sections.insert(countIn, at: 0)
        } else {
            song.sections[0].length += shift
        }
        var cursor = 0
        for index in song.sections.indices { song.sections[index].start = cursor; cursor += song.sections[index].length }
        return song
    }
}

/// What a backing setup makes of a song.
public struct BackingResolution: Equatable, Sendable {
    /// The song as it plays (runtime only).
    public let played: Project
    public let refusals: [BackingRefusal]
    /// Ticks of count-in before the song's first bar (0 without).
    public let countInTicks: Int
    /// True when the click is a track of `played` (`ClickTrack.id`).
    public let clickPlaced: Bool
    /// The vamped part in played ticks.
    public let loop: Range<Int>?

    /// A tick of the saved song in the played song (the count-in moves everything).
    public func playedTick(_ tick: Int) -> Int { tick + countInTicks }
    /// A tick of the played song in the saved song (negative inside the count-in).
    public func songTick(_ tick: Int) -> Int { tick - countInTicks }
}

extension Project {
    /// 69 · Recorded audio that would not follow a tempo or key change: audio clips or a frozen plug-in sound.
    public var hasRecordedAudio: Bool {
        (audioTracks ?? []).contains { !$0.clips.isEmpty } || tracks.contains { $0.pluginFreeze != nil }
    }
}

// MARK: - Click track

/// 69 · The generated click: a melody track with a short square-wave voice on the metronome's own pitches
/// (GrillaKernel's `click()`: beep 96/84, high 103/91, low 84/72; the first is the accent), one note per beat.
/// Fixed ids keep the played song the same from one sync to the next, and let the feel leave it on the grid.
public enum ClickTrack {
    public static let id = UUID(uuidString: "C11C4000-6900-4000-8000-000000000001")!
    public static let patternID = UUID(uuidString: "C11C4000-6900-4000-8000-000000000002")!
    public static let clipID = UUID(uuidString: "C11C4000-6900-4000-8000-000000000003")!
    public static let name = "Click"
    /// A short tick: no sustain, 35 ms decay (the metronome's length).
    public static let voice = SynthPatch(wave: .square, cutoff: 1, resonance: 0, attack: 0, decay: 0.035, sustain: 0, release: 0.02)
    /// A sixteenth: the voice has died away long before.
    public static let noteLength = ppq / 4
    public static let accentVelocity = 112, beatVelocity = 92

    /// The pitch of a click (accent = the first beat of a bar when the setup accents).
    public static func pitch(_ sound: MetronomeSettings.Sound, accent: Bool) -> Int {
        let pitches = [[96, 84], [103, 91], [84, 72]]
        return pitches[min(2, max(0, sound.rawValue))][accent ? 0 : 1]
    }

    /// One bar of clicks; the track's clip repeats it over the whole timeline.
    public static func pattern(_ click: ClickSetup) -> Pattern {
        var pattern = Pattern(length: barTicks)
        pattern.id = patternID
        pattern.notes = (0..<(barTicks / ppq)).map { beat in
            let accent = click.accent && beat == 0
            var note = NoteEvent(tick: beat * ppq, duration: noteLength, pitch: pitch(click.sound, accent: accent), velocity: accent ? accentVelocity : beatVelocity)
            note.id = UUID(uuidString: String(format: "C11C4000-6900-4000-8000-%012X", 0x100 + beat))!
            return note
        }
        return pattern
    }

    /// Appends the click track (call when the song has fewer than 8 tracks).
    static func add(_ click: ClickSetup, to project: inout Project) {
        let pattern = pattern(click)
        var track = Track(role: .melody)
        track.id = id; track.name = name; track.synth = voice
        track.gain = click.levelDB; track.pan = click.split ? 1 : 0
        var clip = Clip(patternID: pattern.id, start: 0, length: project.length)
        clip.id = clipID
        track.clips = [clip]
        project.patterns.append(pattern)
        project.tracks.append(track)
    }

    /// The clicks of a played song: (tick, accent) on every beat of `range`.
    public static func clicks(in project: Project, range: Range<Int>? = nil) -> [(tick: Int, accent: Bool)] {
        guard let index = project.tracks.firstIndex(where: { $0.id == id }) else { return [] }
        let span = range ?? 0..<project.length
        return Compiler.written(project).filter { $0.track == index && span.contains($0.tick) }
            .sorted { $0.tick < $1.tick }
            .map { ($0.tick, $0.velocity == accentVelocity) }
    }
}

// MARK: - Presets

/// 69 · A named minus-one setup saved with the song ("Without bass").
public struct BackingPreset: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var setup: BackingSetup
    public init(name: String, setup: BackingSetup) { self.name = String(name.prefix(Self.nameLimit)); self.setup = setup }

    public static let limit = 32
    public static let nameLimit = 60

    /// Ready-made minus-ones from the song's tracks: "Without melody", "Without bass", "Without drums" and "Just
    /// drums and bass" (English keys; the app localizes them). A suggestion that would silence nothing is left out.
    public static func suggestions(for project: Project) -> [BackingPreset] {
        let audio = project.audioTracks ?? []
        func lanes(_ kinds: Set<StemKind>) -> [UUID] { audio.filter { $0.stem.map { kinds.contains($0.kind) } ?? false }.map(\.id) }
        let melody = project.tracks.filter { $0.role == .melody && $0.id != ClickTrack.id }.map(\.id) + lanes([.vocals])
        let bass = project.tracks.filter { $0.role == .bass }.map(\.id) + lanes([.bass])
        let drums = project.tracks.filter { $0.role == .drums && !$0.clips.isEmpty }.map(\.id) + lanes([.drums])
        let keep = Set(bass + drums)
        let others = project.tracks.filter { $0.id != ClickTrack.id && !keep.contains($0.id) }.map(\.id) + audio.map(\.id).filter { !keep.contains($0) }
        let candidates: [(String, [UUID])] = [("Without melody", melody), ("Without bass", bass), ("Without drums", drums),
                                             ("Just drums and bass", (bass.isEmpty || drums.isEmpty) ? [] : others)]
        return candidates.compactMap { name, ids in ids.isEmpty ? nil : BackingPreset(name: name, setup: BackingSetup(mine: Set(ids))) }
    }

    public func validate() throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, name.count <= Self.nameLimit else { throw MusicError.invalidProject }
        try setup.validate()
    }

    /// Saves `setup` as `name` (replacing a preset of that name). Throws past 32 presets or for an empty name.
    public static func save(_ name: String, setup: BackingSetup, in project: inout Project) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = BackingPreset(name: title, setup: setup)
        try preset.validate()
        var presets = project.backingPresets ?? []
        if let index = presets.firstIndex(where: { $0.name == preset.name }) { presets[index] = preset }
        else { guard presets.count < limit else { throw MusicError.limit }; presets.append(preset) }
        project.backingPresets = presets
    }

    /// The preset called `name`: a saved one first, else a suggestion (a setlist names either).
    public static func named(_ name: String, in project: Project) -> BackingPreset? {
        (project.backingPresets ?? []).first { $0.name == name } ?? suggestions(for: project).first { $0.name == name }
    }

    /// Deletes the preset called `name` (nil again when none is left, so the song writes no key).
    public static func delete(_ name: String, in project: inout Project) {
        project.backingPresets?.removeAll { $0.name == name }
        if project.backingPresets?.isEmpty == true { project.backingPresets = nil }
    }
}

// MARK: - Setlist

/// 69 · Tonight's songs in order: each a saved song and, optionally, the preset it plays with.
public struct Setlist: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var projectID: UUID
        /// A `BackingPreset` name of that song; nil = the song as it is.
        public var preset: String?
        public init(id: UUID = UUID(), projectID: UUID, preset: String? = nil) { self.id = id; self.projectID = projectID; self.preset = preset }
    }
    public var name: String
    public var entries: [Entry]
    /// The entry playing now (an index of `entries`); nil before the set starts.
    public var current: Int?

    public static let limit = 100

    public init(name: String = "Setlist", entries: [Entry] = [], current: Int? = nil) {
        self.name = name; self.entries = Array(entries.prefix(Self.limit)); self.current = current
        normalize()
    }

    public var currentEntry: Entry? { current.flatMap { entries.indices.contains($0) ? entries[$0] : nil } }
    public var hasNext: Bool { (current.map { $0 + 1 } ?? 0) < entries.count }
    public var hasPrevious: Bool { (current ?? 0) > 0 }

    /// Moves to the next song and returns it (nil at the end; the set stays on the last song).
    @discardableResult public mutating func next() -> Entry? {
        let index = current.map { $0 + 1 } ?? 0
        guard entries.indices.contains(index) else { return nil }
        current = index; return entries[index]
    }

    /// Moves to the previous song and returns it (nil at the start).
    @discardableResult public mutating func previous() -> Entry? {
        guard let index = current, index > 0 else { return nil }
        current = index - 1; return entries[index - 1]
    }

    /// Plays `id` now.
    @discardableResult public mutating func select(_ id: UUID) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        current = index; return entries[index]
    }

    public mutating func append(_ projectID: UUID, preset: String? = nil) {
        guard entries.count < Self.limit else { return }
        entries.append(Entry(projectID: projectID, preset: preset))
    }

    public mutating func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index)
        if let current { self.current = index < current ? current - 1 : (index == current ? nil : current) }
        normalize()
    }

    /// Moves an entry up (negative) or down, keeping the song playing now selected.
    public mutating func move(_ id: UUID, by offset: Int) {
        guard let from = entries.firstIndex(where: { $0.id == id }) else { return }
        let to = min(entries.count - 1, max(0, from + offset))
        guard to != from else { return }
        let playing = currentEntry?.id
        let entry = entries.remove(at: from); entries.insert(entry, at: to)
        current = playing.flatMap { id in entries.firstIndex { $0.id == id } }
    }

    /// Songs that were deleted leave the list.
    public mutating func keep(_ projects: Set<UUID>) {
        let playing = currentEntry?.id
        entries.removeAll { !projects.contains($0.projectID) }
        current = playing.flatMap { id in entries.firstIndex { $0.id == id } }
    }

    mutating func normalize() {
        if let index = current, !entries.indices.contains(index) { current = entries.isEmpty ? nil : entries.count - 1 }
    }
}

/// 69 · The setlist on disk: one JSON file in the folder the app gives (Application Support), written atomically.
public struct SetlistStore: Sendable {
    public let url: URL
    public init(folder: URL) { url = folder.appendingPathComponent("setlist.json") }

    /// The saved setlist; an empty one when none was saved or the file cannot be read.
    public func load() -> Setlist {
        guard let data = try? Data(contentsOf: url), data.count <= 1_000_000,
              let value = try? JSONDecoder().decode(Setlist.self, from: data) else { return Setlist() }
        var list = Setlist(name: value.name, entries: value.entries, current: value.current)
        list.normalize()
        return list
    }

    public func save(_ setlist: Setlist) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(setlist).write(to: url, options: .atomic)
    }
}

// MARK: - Cues on the bar

/// 69 · Where the playhead is and where a cue lands: section pads and the pedal cue on the next bar line.
public enum BackingCue {
    /// The first bar line strictly after `tick`.
    public static func nextBar(after tick: Double) -> Int {
        guard tick.isFinite, tick >= 0 else { return 0 }
        return (Int(tick.rounded(.down)) / barTicks + 1) * barTicks
    }

    /// Seconds from `tick` to `target` at `bpm`.
    public static func seconds(from tick: Double, to target: Int, bpm: Double) -> Double {
        guard bpm > 0, tick.isFinite else { return 0 }
        return max(0, Double(target) - tick) / Double(ppq) * 60 / bpm
    }

    /// The index of the part playing at `tick`.
    public static func sectionIndex(at tick: Double, in project: Project) -> Int? {
        SectionNavigation.index(at: Int(max(0, tick).rounded(.down)), in: project.sections)
    }

    /// The part that follows `id` (the one a vamp leads into when it is let go); nil after the last.
    public static func section(after id: UUID, in project: Project) -> Section? {
        guard let index = project.sections.firstIndex(where: { $0.id == id }), index + 1 < project.sections.count else { return nil }
        return project.sections[index + 1]
    }

    /// The part the pedal cues: the next one after the part playing at `tick` (the first part from the count-in).
    public static func nextSection(at tick: Double, in project: Project) -> Section? {
        guard let index = sectionIndex(at: tick, in: project) else { return nil }
        return index + 1 < project.sections.count ? project.sections[index + 1] : nil
    }

    /// Bar and beat (1-based) inside the part playing at `tick`.
    public static func position(at tick: Double, in project: Project) -> BackingPosition? {
        guard let index = sectionIndex(at: tick, in: project) else { return nil }
        let section = project.sections[index]
        let inside = max(0, Int(max(0, tick).rounded(.down)) - section.start)
        return BackingPosition(section: index, bar: inside / barTicks + 1, beat: inside % barTicks / ppq + 1,
                               bars: max(1, section.length / barTicks))
    }
}

/// Bar and beat inside a part, as the stage screen shows them ("3:2 of 8").
public struct BackingPosition: Equatable, Sendable {
    public let section: Int
    public let bar: Int
    public let beat: Int
    public let bars: Int
}

// MARK: - Pedal

/// 69 · A learned foot switch (MIDI CC) for backing mode, kept by the app (not in songs).
public struct BackingPedal: Codable, Equatable, Hashable, Sendable {
    public enum Action: String, Codable, CaseIterable, Sendable { case playStop, nextSection }
    public var action: Action
    public var channel: Int
    public var controller: Int
    public init(action: Action, channel: Int, controller: Int) { self.action = action; self.channel = channel; self.controller = controller }

    public func matches(channel: Int, controller: Int) -> Bool { self.channel == channel && self.controller == controller }

    /// A press: the value crosses into the upper half (64…127) from below (or with nothing before).
    public static func pressed(previous: Int?, value: Int) -> Bool { value >= 64 && (previous ?? 0) < 64 }
}

// MARK: - Export

/// 69 · What the backing export writes: the mix, the mix with the click (split into the ears when the setup splits),
/// the click alone, or every part as a stem with the click among them. All four share one timeline (the count-in
/// bars included), so they line up in a player or a DAW.
public enum BackingExportKind: String, CaseIterable, Sendable {
    case mix, mixWithClick, clickStem, stems
    public var needsClick: Bool { self == .mixWithClick || self == .clickStem }
}

public enum BackingExportError: Error, LocalizedError, Equatable {
    case noClick, noRoomForClick
    public var errorDescription: String? {
        switch self {
        case .noClick: NSLocalizedString("Turn the click on to export it.", tableName: "BackingTrack", comment: "Backing export")
        case .noRoomForClick: NSLocalizedString("The song has 8 tracks, so there is no room for a click track.", tableName: "BackingTrack", comment: "Backing export")
        }
    }
}

public enum BackingExport {
    /// The song a kind renders (the click centred: only the split mix puts it in one ear).
    public static func project(_ kind: BackingExportKind, setup: BackingSetup, song: Project) throws -> BackingResolution {
        var value = setup
        if kind.needsClick { guard value.click != nil else { throw BackingExportError.noClick } }
        if kind == .clickStem || (kind == .mixWithClick && value.click?.split == true) { value.click?.split = false }
        let resolution = value.resolve(song, includeClick: kind != .mix)
        if kind.needsClick, !resolution.clickPlaced { throw BackingExportError.noRoomForClick }
        return resolution
    }

    /// Renders `kind` to `url` (WAV; a zip of WAVs and a manifest for `.stems`) with `OfflineRenderer`.
    public static func render(_ kind: BackingExportKind, setup: BackingSetup, song: Project, to url: URL, settings: WAVSettings = WAVSettings(),
                              samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary(),
                              progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let played = try project(kind, setup: setup, song: song).played
        switch kind {
        case .mix:
            _ = try await OfflineRenderer.render(played, to: url, settings: settings, samples: samples, takes: takes, progress: progress)
        case .mixWithClick where setup.click?.split == true:
            try await renderSplit(played, to: url, settings: settings, samples: samples, takes: takes, progress: progress)
        case .mixWithClick:
            _ = try await OfflineRenderer.render(played, to: url, settings: settings, samples: samples, takes: takes, progress: progress)
        case .clickStem:
            _ = try await OfflineRenderer.render(played, to: url, settings: settings, isolatedTrack: ClickTrack.id, samples: samples, takes: takes, progress: progress)
        case .stems:
            _ = try await StemExporter.render(played, to: url, settings: settings, samples: samples, takes: takes, progress: progress)
        }
        return url
    }

    /// The in-ear file: the whole mix folded to mono on the left, the click on the right.
    static func renderSplit(_ played: Project, to url: URL, settings: WAVSettings, samples: SampleLibrary, takes: any AudioTakeSource,
                            progress: @escaping @Sendable (Double) -> Void) async throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mixURL = folder.appendingPathComponent("backing-mix-" + UUID().uuidString + ".wav")
        let clickURL = folder.appendingPathComponent("backing-click-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: mixURL); try? FileManager.default.removeItem(at: clickURL) }
        var mix = played
        mix.tracks[mix.tracks.firstIndex { $0.id == ClickTrack.id }!].mute = true
        _ = try await OfflineRenderer.render(mix, to: mixURL, settings: settings, samples: samples, takes: takes) { progress($0 * 0.6) }
        _ = try await OfflineRenderer.render(played, to: clickURL, settings: settings, isolatedTrack: ClickTrack.id, samples: samples, takes: takes) { progress(0.6 + $0 * 0.35) }
        let full = try LoudnessMeter.readWAV(mixURL), click = try LoudnessMeter.readWAV(clickURL)
        let frames = max(full.channels.first?.count ?? 0, click.channels.first?.count ?? 0)
        var left = [Float](repeating: 0, count: frames), right = left
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in full.channels where frame < channel.count { sum += channel[frame] }
            left[frame] = sum / Float(max(1, full.channels.count))
            var tick: Float = 0
            for channel in click.channels where frame < channel.count { tick += channel[frame] }
            right[frame] = tick / Float(max(1, click.channels.count))
        }
        try writeWAV(url, left: left, right: right, rate: settings.sampleRate, bits: settings.bitDepth)
        progress(1)
    }

    /// A plain stereo PCM WAV (16 or 24 bit), clipped at full scale.
    static func writeWAV(_ url: URL, left: [Float], right: [Float], rate: Int, bits: Int) throws {
        let bytesPerSample = bits == 16 ? 2 : 3
        let frames = min(left.count, right.count)
        var data = pcmWAVHeader(rate: rate, channels: 2, bits: bytesPerSample * 8, byteCount: frames * 2 * bytesPerSample)
        data.reserveCapacity(data.count + frames * 2 * bytesPerSample)
        let scale = bytesPerSample == 2 ? 32767.0 : 8388607.0
        for frame in 0..<frames {
            for sample in [left[frame], right[frame]] {
                let value = Double(sample.isFinite ? sample : 0)
                let raw = UInt32(bitPattern: Int32((max(-1, min(1, value)) * scale).rounded()))
                data.append(UInt8(raw & 255)); data.append(UInt8((raw >> 8) & 255))
                if bytesPerSample == 3 { data.append(UInt8((raw >> 16) & 255)) }
            }
        }
        try data.write(to: url, options: .atomic)
    }
}
