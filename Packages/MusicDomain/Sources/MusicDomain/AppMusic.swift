import Foundation

/// 84 · Which melodies, lyrics and band of a song are the app's own.
///
/// The composer never replaces the musician's own music: in a song that holds any it keeps the parts, their length and their chords
/// and writes around them. Until 84 it took its own melody from the last song for the musician's, so a second song asked for in words
/// kept the first one's parts, chords, instruments and balance. The song now remembers what the app wrote (`Project.appMusic`): a
/// melody or lyrics that still read as they were written may give way to the next song; one changed note makes them the musician's.
/// The same goes for a track with the sound the app gave it: another sound picked for it makes the track the musician's.
public enum AppMusic {
    /// How many fingerprints a song keeps.
    public static let limit = 256

    /// Remembers every melody, all lyrics, every track's sound and every muted track of `project` that `before` did not have as the
    /// app's (all of them without `before`), and forgets the ones that are no longer in the song.
    /// `choseKeyAndTempo`: the app was free to choose them, so they are its own even where they came out as before.
    public static func record(_ project: inout Project, since before: Project? = nil, choseKeyAndTempo: Bool = false) {
        func all(_ song: Project) -> Set<Int> { prints(song).union(song.tracks.map(sound)).union(song.tracks.filter(\.mute).map(silence)) }
        let theirs = before.map { song in all(song).subtracting(song.appMusic ?? []) } ?? []
        var written = Set(all(project).subtracting(theirs).sorted().prefix(limit))
        // The chords, the beats, the key and the tempo as well (`wroteWhole`), when all of them find room beside the rest.
        func whole(_ song: Project) -> Set<Int> { frame(song).union([keyAndTempo(song)]) }
        let kept = before.map { song in whole(song).subtracting(song.appMusic ?? []) } ?? []
        var more = whole(project).subtracting(kept)
        if choseKeyAndTempo { more.insert(keyAndTempo(project)) }
        if written.count + more.count <= limit { written.formUnion(more) }
        project.appMusic = written.sorted()
    }

    /// True when the song holds music of the musician's own: a recording, or lyrics or a melody that the app did not write or that
    /// were changed since.
    public static func hasOwn(_ project: Project) -> Bool {
        if !(project.audioTracks ?? []).isEmpty { return true }
        return !prints(project).isSubset(of: project.appMusic ?? [])
    }

    /// The tracks that play a melody of the musician's own.
    static func ownTracks(_ project: Project) -> Set<UUID> {
        let known = Set(project.appMusic ?? [])
        return Set(project.tracks.filter { track in track.role == .melody && notes(of: track, in: project).contains { !known.contains(print($0)) } }.map(\.id))
    }

    /// The song as the next one is written over it: without the band, the balance and the master the app gave the last song, so the
    /// second song starts where the first did, on a new project's tracks. What the musician chose stays: a locked track, a sound they
    /// picked or recorded, a plug-in. A song the app wrote nothing in, or with the musician's own music in it, comes back as it is;
    /// only the tracks the app muted for the last song (drums asked for alone) sound again.
    public static func cleared(_ project: Project) -> Project {
        guard let known = project.appMusic else { return project }
        let written = Set(known)
        var song = project
        for index in song.tracks.indices where song.tracks[index].mute && written.contains(silence(song.tracks[index])) { song.tracks[index].mute = false }
        guard !hasOwn(project) else { return song }
        // The chords and the drums are the two tracks every song has: they start over with a new track's sound and fader.
        let first = Set([TrackRole.harmony, .drums].compactMap { role in project.tracks.first { $0.role == role }?.id })
        song.tracks = song.tracks.compactMap { track in
            guard track.locked != true, written.contains(sound(track)) else { return track }
            guard first.contains(track.id) else { return nil }
            var fresh = Track(role: track.role)
            fresh.id = track.id; fresh.clips = track.clips; fresh.name = track.name; fresh.color = track.color
            return fresh
        }
        AutoMaster.forget(&song)
        song.removeUnusedPatterns()
        return song
    }

    // MARK: Fingerprints

    /// The melodies (one per pattern a melody track plays) and the lyrics (one per part), as fingerprints.
    static func prints(_ project: Project) -> Set<Int> {
        var result = Set<Int>()
        for section in project.sections {
            let words = (section.lyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { result.insert(hash(words.utf8.map(Int.init))) }
        }
        for track in project.tracks where track.role == .melody {
            for notes in notes(of: track, in: project) { result.insert(print(notes)) }
        }
        return result
    }

    /// What plays a track, and that it is this track: not its faders, its tone or its notes.
    static func sound(_ track: Track) -> Int {
        struct Sound: Encodable {
            let id: UUID, studio: String?, picked: Bool?, synth: SynthPatch?, sample: SampleAsset?, pads: [Int: SampleAsset]?, ownPads: [Int]?
            let voice: GuideVoiceSettings?, plugin: PluginReference?, frozen: FrozenSound?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let value = Sound(id: track.id, studio: track.studioSound, picked: track.instrumentRealism, synth: track.synth, sample: track.instrumentSample,
                          pads: track.padSamples, ownPads: track.studioKitOwnPads, voice: track.guideVoice, plugin: track.instrumentPlugin, frozen: track.pluginFreeze)
        return hash(((try? encoder.encode(value)) ?? Data(track.id.uuidString.utf8)).map(Int.init))
    }

    /// That this track is muted: the app mutes the band under drums asked for alone.
    static func silence(_ track: Track) -> Int { hash(Data((track.id.uuidString + " mute").utf8).map(Int.init)) }

    private static func notes(of track: Track, in project: Project) -> [[NoteEvent]] {
        let used = Set(track.clips.map(\.patternID))
        return project.patterns.filter { used.contains($0.id) }.compactMap(\.notes).filter { !$0.isEmpty }
    }

    private static func print(_ notes: [NoteEvent]) -> Int {
        let rows = notes.map { [$0.tick, $0.pitch, $0.duration, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) }
        return hash(rows.flatMap { $0 })
    }

    /// FNV-1a over the values, cut to 52 bits: JSON readers keep such a number exactly.
    static func hash(_ values: [Int]) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for value in values {
            var rest = UInt64(bitPattern: Int64(value))
            for _ in 0..<8 { hash = (hash ^ (rest & 0xff)) &* 0x100_0000_01b3; rest >>= 8 }
        }
        return Int(hash >> 12)
    }
}
