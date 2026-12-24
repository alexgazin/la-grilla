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
    /// app's (all of them without `before`), and forgets the ones that are no longer in the song. The chords, the beats, the
    /// arrangement, the key and the tempo as well (`wroteWhole`), when all of them find room beside the rest.
    /// `chose`: what the app was free to choose, so it is its own even where it came out as before; so are the sounds of the tracks in
    /// `voiced`. `given`: what the musician typed, picked or named in the words, which is theirs whoever wrote it into the song.
    public static func record(_ project: inout Project, since before: Project? = nil, chose: Choices = [], given: Choices = [], voiced: Set<UUID> = []) {
        func all(_ song: Project) -> Set<Int> { prints(song).union(song.tracks.map(sound)).union(song.tracks.filter(\.mute).map(silence)) }
        let theirs = before.map { song in all(song).subtracting(song.appMusic ?? []) } ?? []
        let apps = all(project).subtracting(theirs).union(project.tracks.filter { voiced.contains($0.id) }.map(sound))
        // A song without a list says of no sound who picked it, and still does not where the app writes on in it.
        let unknown = Set(before.map { song in song.tracks.filter { song.appMusic?.contains(unsure($0)) ?? true }.map(sound) } ?? [])
        let unsaid = project.tracks.filter { hasSound($0) && unknown.contains(sound($0)) && !apps.contains(sound($0)) }.map(unsure)
        var written = Set(apps.sorted().prefix(limit - min(limit, unsaid.count))).union(unsaid.prefix(limit))
        let more = whole(project, since: before, chose: chose, given: given)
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
    /// picked or recorded, a plug-in, and the whole band where `words` ask for the same instruments. A song the app wrote nothing in, or
    /// with the musician's own music in it, comes back as it is; only the tracks the app muted for the last song (drums asked for alone)
    /// sound again.
    public static func cleared(_ project: Project, words: String = "") -> Project {
        // A new project is no last song: its tracks are the ones the next song starts on.
        guard let known = project.appMusic, !isNew(project) else { return project }
        var written = Set(known), song = project
        for index in song.tracks.indices where song.tracks[index].mute && written.contains(silence(song.tracks[index])) { song.tracks[index].mute = false }
        guard !hasOwn(project) else { return song }
        // The chords and the drums are the two tracks every song has: they start over with a new track's sound and fader.
        let first = Set([TrackRole.harmony, .drums].compactMap { role in project.tracks.first { $0.role == role }?.id })
        let sameBand = InstrumentRequest.keepsSounds(words)
        var tracks: [Track] = []
        for track in song.tracks {
            guard track.locked != true, !sameBand, written.contains(sound(track)) else { tracks.append(track); continue }
            guard first.contains(track.id) else { continue }
            let fresh = unplayed(track, in: song)
            if fresh.studioSound != nil { written.remove(sound(track)); written.insert(sound(fresh)) }
            tracks.append(fresh)
        }
        song.tracks = tracks
        song.appMusic = written.sorted()
        AutoMaster.forget(&song)
        song.removeUnusedPatterns()
        return song
    }

    /// The track with the sound and the fader of a new one. A new song's chords start on the studio piano, the app's choice as well; over a
    /// handpan no band picks another sound for them.
    static func unplayed(_ track: Track, in song: Project) -> Track {
        var fresh = Track(role: track.role)
        fresh.id = track.id; fresh.clips = track.clips; fresh.name = track.name; fresh.color = track.color
        if fresh.role == .harmony, song.studioMix != nil, StudioSoundPCM.kernelSupportsLGS2 { fresh.studioSound = StudioSound.pianoV2.rawValue }
        return fresh
    }

    /// The tracks the app muted for the last words, under drums asked for alone or for "only bass and drums"; not the ones the musician muted.
    private static func muted(_ project: Project) -> Set<UUID> {
        let known = Set(project.appMusic ?? [])
        return Set(project.tracks.filter { $0.mute && $0.locked != true && known.contains(silence($0)) }.map(\.id))
    }

    /// The band the app muted ("solo tabla", "only bass and drums") plays again when the next words for the same song name an instrument, a
    /// bass, chords or a style.
    static func wake(_ project: inout Project, before: Project, words: String) {
        let muted = muted(before)
        guard !muted.isEmpty, namesBand(words) else { return }
        for index in project.tracks.indices where muted.contains(project.tracks[index].id) { project.tracks[index].mute = false }
    }

    /// The song is drums asked for alone, and the words for it name nobody else ("a little faster", a next part): the solo goes on.
    static func soloGoesOn(_ project: Project, words: String) -> Bool {
        let muted = muted(project), own = ownTracks(project)
        return !muted.isEmpty && !namesBand(words)
            && project.tracks.allSatisfy { $0.role == .drums || $0.mute || $0.locked == true || own.contains($0.id) || $0.studioSound == TanpuraDrone.sound }
    }

    private static func namesBand(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text), readings = InstrumentRequest.readings(words)
        if readings.contains(where: { !$0.negated && !$0.entry.isKit }) || InstrumentRequest.mentionsBass(text) { return true }
        let named = Set(readings.flatMap { $0.index..<($0.index + $0.length) }), rest = words.indices.filter { !named.contains($0) }
        if rest.contains(where: { index in ["chord", "band", "аккорд", "групп"].contains { words[index].hasPrefix($0) } && !InstrumentRequest.negated(words, at: index) }) { return true }
        // The tabla is no style by itself.
        let style = rest.map { words[$0] }.joined(separator: " ")
        return RulesBackingComposer.styleGenre(style) != nil || StyleBand.style(style) != nil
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
            let edits: [Int: PadSampleEditRecord]?, voice: GuideVoiceSettings?, plugin: PluginReference?, frozen: FrozenSound?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let value = Sound(id: track.id, studio: track.studioSound, picked: track.instrumentRealism, synth: track.synth, sample: track.instrumentSample,
                          pads: track.padSamples, ownPads: track.studioKitOwnPads, edits: track.padEdits, voice: track.guideVoice, plugin: track.instrumentPlugin, frozen: track.pluginFreeze)
        return hash(((try? encoder.encode(value)) ?? Data(track.id.uuidString.utf8)).map(Int.init))
    }

    /// That nobody can tell who picked the track's sound: the song is older than the list. Such a sound gives way to the style's band as it did
    /// before the list, and is never taken off its track as the app's own.
    static func unsure(_ track: Track) -> Int { hash([11, sound(track)]) }

    /// The kit that came to the drums with a beat or a loop is the app's: somebody chose the beat, and it is gone in the next song.
    /// `last`: the drum track as it was. A song without a list stays without one.
    static func kitCame(with track: Track, to project: inout Project, last: Track? = nil) {
        guard let known = project.appMusic else { return }
        let list = Set(known).subtracting(last.map { [sound($0)] } ?? []).union([sound(track)])
        if list.count <= limit { project.appMusic = list.sorted() }
    }

    /// That this track is muted: the app mutes the band under drums asked for alone.
    static func silence(_ track: Track) -> Int { hash(Data((track.id.uuidString + " mute").utf8).map(Int.init)) }

    static func notes(of track: Track, in project: Project) -> [[NoteEvent]] {
        patterns(of: track, in: project).compactMap(\.notes).filter { !$0.isEmpty }
    }

    /// The bends, the vibrato and the syllables count where a note has them, so a melody without any keeps its print.
    static func print(_ notes: [NoteEvent]) -> Int {
        let rows = notes.map { note -> [Int] in
            let row = [note.tick, note.pitch, note.duration, note.velocity]
            guard note.expression != nil || note.syllable != nil else { return row }
            return row + [note.expression.map(fingerprint) ?? 0, note.syllable.map { hash($0.utf8.map(Int.init)) } ?? 0]
        }
        return hash(rows.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 })
    }

    /// Anything the song file can hold, as one number.
    static func fingerprint(_ value: some Encodable) -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return hash(((try? encoder.encode(value)) ?? Data()).map(Int.init))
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
