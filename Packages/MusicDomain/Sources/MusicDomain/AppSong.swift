import Foundation

/// 84 · Whether a whole song is still as the app wrote it: the chords, the beat and the arrangement too, not only the melodies, the
/// words and the sounds.
///
/// The composer opened from Tools locks the written chords and keeps the key and the tempo, so that a backing goes under the musician's own
/// progression. Over a song the app had written itself, that made every next one a copy: the same parts, chords, tempo and band. Nothing of
/// such a song needs keeping unless somebody changed it, or gave it to the app in the first place.
extension AppMusic {
    /// What somebody decides about a song beside its melodies, words and sounds: the app when it was free to, or the musician who typed,
    /// picked or named it.
    public struct Choices: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let chords = Choices(rawValue: 1), key = Choices(rawValue: 2), tempo = Choices(rawValue: 4)
        /// The parts, their order and lengths, and how each is played.
        public static let form = Choices(rawValue: 8)
        /// 85: how many ghost strokes the drums play (`DrumTouch.ghosts`).
        static let ghosts = Choices(rawValue: 16)
    }

    /// True when the chords, the beats, the arrangement, the melodies and the words are all the app's: one changed chord or hit, or a part
    /// moved by hand, makes it false. The mix, the sounds (`KeptSounds`), the tempo and the key may differ. A song saved before the
    /// arrangement was remembered counts as changed, so nothing of it is lost.
    public static func wroteWhole(_ project: Project) -> Bool {
        guard let known = project.appMusic, !hasOwn(project) else { return false }
        let frame = chords(project).union(beats(project))
        return !frame.isEmpty && frame.isSubset(of: known) && choseForm(project)
    }

    /// True when the arrangement is the app's: nobody moved a part, a clip or a marker since.
    static func choseForm(_ project: Project) -> Bool { (project.appMusic ?? []).contains(arrangement(project)) }

    /// True when the app chose the key the song has now, or its tempo, and nobody has moved it since.
    public static func choseKey(_ project: Project) -> Bool { (project.appMusic ?? []).contains(key(project)) }
    public static func choseTempo(_ project: Project) -> Bool { (project.appMusic ?? []).contains(tempo(project)) }

    /// A new project nobody has written in: the app remembers it empty, as it made it.
    static func isNew(_ project: Project) -> Bool { !holdsMusic(project) && choseForm(project) }

    /// Parts laid out by hand before there is any music in them. One part alone says nothing: every new project has it.
    static func isLaidOut(_ project: Project) -> Bool {
        project.sections.count > 1 && project.appMusic != nil && !holdsMusic(project) && !choseForm(project)
    }

    /// Whether any clip of the song, or a recording, holds something to hear.
    static func holdsMusic(_ project: Project) -> Bool {
        !(project.audioTracks ?? []).isEmpty || project.patterns.contains(where: plays)
    }

    static func plays(_ pattern: Pattern) -> Bool { !pattern.chords.isEmpty || !pattern.drums.isEmpty || !(pattern.notes ?? []).isEmpty }

    // MARK: What of a song is the app's

    /// The chords, the beats, the arrangement, the key and the tempo of `project` that are the app's after it wrote on `before`.
    static func whole(_ project: Project, since before: Project?, chose: Choices, given: Choices) -> Set<Int> {
        let known = Set(before?.appMusic ?? [])
        // Chords and hits that were there and were not the app's stay the musician's.
        var result = beats(project).subtracting(before.map { beats($0).subtracting(known) } ?? [])
        if !given.contains(.chords) {
            result.formUnion(chords(project).subtracting(chose.contains(.chords) ? [] : before.map { chords($0).subtracting(known) } ?? []))
        }
        // What the app left alone belongs to whom it belonged before.
        func isApps(_ choice: Choices, _ print: (Project) -> Int) -> Bool {
            guard !given.contains(choice) else { return false }
            guard let before, !chose.contains(choice) else { return true }
            return known.contains(print(before)) || print(before) != print(project)
        }
        if isApps(.key, key) { result.insert(key(project)) }
        if isApps(.tempo, tempo) { result.insert(tempo(project)) }
        if project.drumTouch?.ghosts != nil, isApps(.ghosts, ghosts) { result.insert(ghosts(project)) }   // 85
        // An arrangement made by hand stays the musician's when the app writes on in it.
        if !given.contains(.form), chose.contains(.form) || (before.map { choseForm($0) || !(holdsMusic($0) || isLaidOut($0)) } ?? true) {
            result.insert(arrangement(project))
        }
        return result
    }

    // MARK: Fingerprints

    /// The chords of every pattern that plays, as fingerprints.
    static func chords(_ project: Project) -> Set<Int> {
        Set(project.tracks.filter { $0.role == .harmony }.flatMap { track in patterns(of: track, in: project).filter { !$0.chords.isEmpty }.map(chords) })
    }

    /// The beats of every pattern that plays, as fingerprints.
    static func beats(_ project: Project) -> Set<Int> {
        Set(project.tracks.filter { $0.role == .drums }.flatMap { track in patterns(of: track, in: project).filter { !$0.drums.isEmpty }.map(beats) })
    }

    /// The patterns a track plays, with the ones it keeps as a clip's variants.
    static func patterns(of track: Track, in project: Project) -> [Pattern] {
        let used = Set(track.clips.flatMap { [$0.patternID] + ($0.variants ?? []) })
        return project.patterns.filter { used.contains($0.id) }
    }

    private static func chords(_ pattern: Pattern) -> Int {
        struct Row: Encodable { let tick: Int, duration: Int, chord: Chord, velocity: Int? }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let rows = pattern.chords.sorted { ($0.tick, $0.duration) < ($1.tick, $1.duration) }
            .map { Row(tick: $0.tick, duration: $0.duration, chord: $0.chord, velocity: $0.velocity) }
        return hash([1] + ((try? encoder.encode(rows)) ?? Data(pattern.id.uuidString.utf8)).map(Int.init))
    }

    /// A hit with its chance and its ratchet; one of a take that somebody muted counts as silent.
    static func beats(_ pattern: Pattern) -> Int {
        let muted = Set((pattern.drumTakes ?? []).filter { $0.muted == true }.map(\.id))
        let rows = pattern.drums.map { hit in
            [hit.tick, hit.pad, hit.velocity, hit.probability ?? 100, hit.take.map { muted.contains($0) ? 2 : 1 } ?? 0, hit.ratchet ?? 1]
        }
        return hash([2] + rows.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 })
    }

    static func key(_ project: Project) -> Int { hash([3, project.keyRoot, project.minor ? 1 : 0]) }
    static func tempo(_ project: Project) -> Int { hash([4, Int((project.bpm * 100).rounded())]) }

    /// The arrangement as one fingerprint: the parts in their order with the way each is played, where every clip lies and what it plays, the
    /// muted pads, the movements drawn over the timeline, the markers, the notes on its parts and the song's feel. Not the faders, the sounds, the colours or a clip
    /// that holds nothing; the words have prints of their own.
    static func arrangement(_ project: Project) -> Int {
        struct Part: Encodable { let name: String, length: Int, transpose: Int, sweep: [Int], backing: SectionBacking?, transition: SectionTransition? }
        let places = Dictionary(project.tracks.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        func amount(_ value: Double) -> Int { Int((value * 1000).rounded()) }
        var values = [5, amount(project.bassGate), project.bassOctave, FeelLevel.allCases.firstIndex(of: project.feel ?? FeelLevel.none) ?? 0]
        for section in project.sections {
            // Tracks by their place in the song: an id says nothing to somebody who listens.
            var backing = section.backing?.stored
            let resting = (backing?.restingTracks ?? []).compactMap { places[$0] }.sorted()
            backing?.restingTracks = nil
            let part = Part(name: section.name, length: section.length, transpose: section.transpose ?? 0,
                            sweep: section.filterSweep.map { [amount($0.from), amount($0.to)] } ?? [], backing: backing?.stored, transition: section.transition?.stored)
            values += [6, fingerprint(part)] + resting
        }
        let patterns = Dictionary(project.patterns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, track) in project.tracks.enumerated() {
            // The bass plays from the chords and has no clips; a track that holds nothing yet says nothing.
            if track.role == .bass || track.mutedPads?.isEmpty == false { values += [7, index] + (track.mutedPads ?? []).sorted() }
            for lane in (track.automation ?? []).sorted(by: { $0.parameter.rawValue < $1.parameter.rawValue }) {
                values += [8, index, lane.parameter == .level ? 0 : 1] + lane.points.flatMap { [$0.tick, amount($0.value)] }
            }
            for clip in track.clips.sorted(by: { $0.start < $1.start }) {
                func plays(_ id: UUID) -> Int? { patterns[id].flatMap { content(of: $0, role: track.role) } }
                let now = plays(clip.patternID), others = (clip.variants ?? []).compactMap(plays)
                guard now != nil || !others.isEmpty else { continue }
                values += [9, index, clip.start, clip.length, clip.offset, clip.muted == true ? 1 : 0, patterns[clip.patternID]?.length ?? 0, now ?? 0] + others
            }
        }
        // A co-author's note on a part speaks of that part; one that is settled says nothing any more.
        for (index, section) in project.sections.enumerated() {
            for text in (project.notes ?? []).filter({ $0.sectionID == section.id && $0.resolved != true }).map(\.text).sorted() { values += [12, index, hash(text.utf8.map(Int.init))] }
        }
        for marker in (project.markers ?? []).sorted(by: { ($0.tick, $0.text) < ($1.tick, $1.text) }) { values += [10, marker.tick, hash(marker.text.utf8.map(Int.init))] }
        return hash(values)
    }

    /// What a track of this role plays from a pattern; nil when that is nothing.
    private static func content(of pattern: Pattern, role: TrackRole) -> Int? {
        switch role {
        case .harmony: pattern.chords.isEmpty ? nil : chords(pattern)
        case .drums: pattern.drums.isEmpty ? nil : beats(pattern)
        case .melody: (pattern.notes ?? []).isEmpty ? nil : print(pattern.notes ?? [])
        case .bass: nil
        }
    }
}
