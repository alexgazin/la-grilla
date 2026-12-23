import Foundation

/// 84 · Whether a whole song is still as the app wrote it: the chords and the beat too, not only the melodies, the words and the sounds.
///
/// The composer opened from Tools locks the written chords and keeps the key and the tempo, so that a backing goes under the musician's own
/// progression. Over a song the app had written itself, that made every next one a copy: the same parts, chords, tempo and band. Nothing of
/// such a song needs keeping unless somebody changed it.
extension AppMusic {
    /// True when the chords, the beats, the melodies, the words and the sounds are all the app's: one changed chord or hit makes it false.
    /// The mix, the tempo and the key may differ.
    public static func wroteWhole(_ project: Project) -> Bool {
        guard let known = project.appMusic, !hasOwn(project) else { return false }
        let frame = frame(project)
        return !frame.isEmpty && frame.isSubset(of: known)
    }

    /// True when the app chose the key and the tempo the song has now, and nobody has moved them since.
    public static func choseKeyAndTempo(_ project: Project) -> Bool { (project.appMusic ?? []).contains(keyAndTempo(project)) }

    /// The chords and the beats of every pattern that plays, as fingerprints.
    static func frame(_ project: Project) -> Set<Int> {
        struct Row: Encodable { let tick: Int, duration: Int, chord: Chord, velocity: Int? }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var result = Set<Int>()
        for track in project.tracks where track.role == .harmony || track.role == .drums {
            let used = Set(track.clips.map(\.patternID))
            for pattern in project.patterns where used.contains(pattern.id) {
                if track.role == .harmony, !pattern.chords.isEmpty {
                    let rows = pattern.chords.sorted { ($0.tick, $0.duration) < ($1.tick, $1.duration) }
                        .map { Row(tick: $0.tick, duration: $0.duration, chord: $0.chord, velocity: $0.velocity) }
                    result.insert(hash([1] + ((try? encoder.encode(rows)) ?? Data(pattern.id.uuidString.utf8)).map(Int.init)))
                }
                if track.role == .drums, !pattern.drums.isEmpty {
                    let rows = pattern.drums.map { [$0.tick, $0.pad, $0.velocity, $0.probability ?? 100, $0.take == nil ? 0 : 1] }.sorted { $0.lexicographicallyPrecedes($1) }
                    result.insert(hash([2] + rows.flatMap { $0 }))
                }
            }
        }
        return result
    }

    static func keyAndTempo(_ project: Project) -> Int { hash([3, Int((project.bpm * 100).rounded()), project.keyRoot, project.minor ? 1 : 0]) }
}
