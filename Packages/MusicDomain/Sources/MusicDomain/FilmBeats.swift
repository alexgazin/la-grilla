import Foundation

// MARK: - 84 · Drums for film music

/// A film score got the beats that share its half-time feel: trap and drill, with rolling hats, under an orchestra. It has drums of its
/// own: a bass drum and low drums, no hats; a sad piano theme only the soft pulse.
enum FilmBeats {
    static let presets: [BeatPreset] = [
        BeatPreset("film-pulse", "Film Pulse", .world, bpm: 72, kit: .world, bass: nil, [
            (0, "X.......x.......|X.......x...o..."), (8, "....o.......o...|....o.......o.o.")]),
        BeatPreset("film-drums", "Film Drums", .world, bpm: 88, kit: .world, bass: nil, [
            (0, "X.....x.X.......|X.....x.X...x..."), (6, "....x.......x...|....x.......x.x."), (8, "..x...x...x...x.|..x...x...x.x.xx")]),
        BeatPreset("film-tension", "Film Tension", .world, bpm: 100, kit: .world, bass: nil, [
            (0, "X...............|X.........x....."), (8, "x.x.x...x.x.x...|x.x.x...x.x.xoxo"), (6, "............x...|........x...x...")]),
    ]
    static let ids = Set(presets.map(\.id))
    /// The beats in the order they are tried.
    static let order = presets.map(\.id)

    /// The words ask for something quiet or sad: the pulse alone.
    static func isQuiet(_ words: String) -> Bool {
        RulesBackingComposer.positiveGenreWords(words).contains { word in ["sad", "calm", "quiet", "gentle", "tender", "груст", "печал", "спокойн", "тих", "нежн", "лирич"].contains { word.hasPrefix($0) } }
    }

    /// The film beat of a part; nil where the song is no film music.
    static func turn(_ profile: MusicStyleProfile?, words: String, variation: Int) -> BeatPreset? {
        guard let profile, profile.curatedBeats == order else { return nil }
        return isQuiet(words) ? presets[0] : presets[(variation + 1) % presets.count]
    }
}
