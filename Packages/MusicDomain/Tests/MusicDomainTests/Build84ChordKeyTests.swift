import Foundation
import Testing
@testable import MusicDomain

/// 84 · A request that writes its chords and names no key is in the key of those chords (it was a key picked by the letters of the
/// request: the same song was in G in English and in E♭ in Russian).
@Suite struct Build84ChordKeyTests {
    @Test(arguments: [
        ("C G Am F", 0, false), ("G D Em C", 7, false), ("D A Bm G", 2, false), ("Bb F Gm Eb", 10, false), ("F Bb C F", 5, false),
        ("Dm7 G7 Cmaj7", 0, false), ("Dm7 G7 Cmaj7 A7", 0, false), ("Bm7 E7 Amaj7 Amaj7", 9, false),
        ("Am F C G", 9, true), ("Am Dm E7 Am", 9, true), ("Em C G D", 4, true), ("Cm Ab Eb Bb", 0, true), ("Dm Bb Gm A7", 2, true),
        ("Fm Db Ab Eb", 5, true), ("Dm9 Gm7 Bbmaj7 A7", 2, true), ("Am Am Am Am", 9, true),
        ("A7 D7 A7 E7", 9, false), ("E A E B", 4, false),
        // Borrowed from the minor key on the same note, and chords without a third.
        ("C Bb G Ab", 0, false), ("C Fm C G", 0, false), ("E5 G5 A5 E5", 4, true), ("A5 F5 C5 G5", 9, true), ("G B C Cm", 7, false),
        // The first chord is not home: the notes and the cadence say so.
        ("F G C Am", 0, false), ("F Am C G", 0, false), ("F G Em Am", 9, true), ("C D Bm Em", 4, true), ("C G D Am", 7, false),
        ("Fmaj7 Em7 Dm7 Cmaj7", 0, false), ("Ebmaj7 Dm7 Gm7 Gm7", 7, true), ("Am7 D7 Gmaj7 Cmaj7", 7, false), ("Am Dm G C", 0, false),
        ("Bb C Dm Dm", 2, true), ("Abmaj7 Bb7 Gm7 Cm7", 0, true), ("Dbmaj7 C7 Fm Ab", 5, true), ("Am C G D", 7, false),
        // Two chords, a dominant of the next chord, a blues, a mixolydian riff, whole standards.
        ("C F C F", 0, false), ("G C G C", 7, false), ("Am Dm Am Dm", 9, true), ("C7 Fmaj7", 5, false), ("Cm Fm Cm G7", 0, true),
        ("C A7 Dm G", 0, false), ("E7 A7 D7 G", 7, false), ("E D A E", 4, false),
        ("A7 A7 A7 A7 D7 D7 A7 A7 E7 D7 A7 E7", 9, false),
        ("Am7 Dm7 G7 Cmaj7 Fmaj7 Bm7b5 E7 Am7", 9, true), ("Cm7 F7 Bbmaj7 Ebmaj7 Am7b5 D7 Gm Gm", 7, true),
        ("Am Dm G C F Bdim E E", 9, true), ("C G Am E F G C Am", 0, false)
    ]) func theKeyOfAProgression(_ chords: String, _ root: Int, _ minor: Bool) throws {
        let key = try #require(ChordKeyFinder.key(ofSymbols: chords.split(separator: " ").map(String.init)))
        #expect(key.root == root && key.minor == minor, "\(chords): \(Chord.roots[key.root]) \(key.minor ? "minor" : "major")")
    }

    @Test func transposedChordsAreInTheTransposedKey() throws {
        for symbols in [["C", "G", "Am", "F"], ["Am", "F", "C", "G"], ["Dm7", "G7", "Cmaj7"], ["C", "Bb", "G", "Ab"], ["Am", "Dm", "E7", "Am"]] {
            let chords = try symbols.map { try Chord.parse($0) }, key = try #require(ChordKeyFinder.key(of: chords))
            for step in 1..<12 {
                let moved = chords.map { Chord(root: ($0.root + step) % 12, quality: $0.quality) }
                let other = try #require(ChordKeyFinder.key(of: moved))
                #expect(other.root == (key.root + step) % 12 && other.minor == key.minor, "\(symbols) up \(step)")
            }
        }
    }

    @Test func nothingWrittenGivesNoKey() {
        #expect(ChordKeyFinder.key(of: []) == nil)
        #expect(ChordKeyFinder.key(ofSymbols: ["Am", "лес"]) == nil)
    }

    @Test(arguments: [
        ("Лоу-фай; аккорды: Em C G D", 4, true), ("House; chords: Fm Db Ab Eb", 5, true), ("Jazz; chords: Bm7 E7 Amaj7 Amaj7", 9, false)
    ]) func aSketchWithChordsIsInTheirKey(_ words: String, _ root: Int, _ minor: Bool) throws {
        for seed in 1...4 {
            var brief = TrackBrief(); brief.seed = UInt32(seed)
            let read = try brief.suggesting(words)
            #expect(read.root == root && read.minor == minor, "\(words) \(seed): \(Chord.roots[read.root]) \(read.minor)")
        }
    }

    @Test func aKeyInTheWordsStays() throws {
        let read = try TrackBrief().suggesting("House in G minor; chords: Cm Eb Bb D7")
        #expect(read.root == 7 && read.minor)
        let form = try #require(try TrackBrief.offlineCreationRequest("Song in A minor. Verse 8 bars: C G Am F. Chorus 8 bars: F G C Am.", seed: 3))
        #expect(form.root == 9 && form.minor)
    }

    @Test func aSongFormWithChordsIsInTheirKey() throws {
        for seed in 1...4 {
            let form = try #require(try TrackBrief.offlineCreationRequest("Verse 8 bars: Em C G D. Chorus 8 bars: C G D Em.", seed: UInt32(seed)))
            #expect(form.root == 4 && form.minor, "\(Chord.roots[form.root])")
        }
    }

    /// The flute's bar before the beat plays in the key of the chords that follow it.
    @Test func theFluteIntroOfAChillhopSongIsInTheKeyOfItsChords() throws {
        let words = "A chillhop song. One bar of flute for the intro, then the beat comes in. First part: chords Fm Db Ab Eb for 16 bars. The second part is an arpeggio of those chords. Finish with a gong hit."
        let brief = try #require(try TrackBrief.offlineCreationRequest(words, seed: 5))
        #expect(brief.root == 5 && brief.minor)
        let song = try brief.makeProject(name: "Intro")
        #expect(song.keyRoot == 5 && song.minor)
    }
}
