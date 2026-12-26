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
        ("Am Dm G C F Bdim E E", 9, true), ("C G Am E F G C Am", 0, false),
        // One dominant seventh in front of its own home is no blues; with the plain chord on the same note it is.
        ("G7 Am7 Cmaj7", 0, false), ("G7 Em7 Cmaj7", 0, false), ("G7 Am C", 0, false), ("D7 Em7 Gmaj7", 7, false), ("C F C7 C7", 0, false)
    ]) func theKeyOfAProgression(_ chords: String, _ root: Int, _ minor: Bool) throws {
        let key = try #require(ChordKeyFinder.key(ofSymbols: chords.split(separator: " ").map(String.init)))
        #expect(key.root == root && key.minor == minor, "\(chords): \(Chord.roots[key.root]) \(key.minor ? "minor" : "major")")
    }

    /// A blues or a funk vamp on dominant sevenths is home on its first chord: E9 to A9 and back is no way into A.
    @Test(arguments: [
        ("C7 C7 F7 C7", 0), ("C7 C7 C7 C7 F7 F7 C7 C7", 0), ("E9 E9 A9 E9", 4), ("A7 A7 D7 A7", 9), ("G7 C7 G7 G7", 7), ("Bb7 Eb7 Bb7 Bb7", 10), ("G9 C9", 7), ("A13 D9 A13 D9", 9), ("D9 G13 D9 G13", 2),
        ("E7#9 E7#9 A7 E7#9", 4), ("C7 Bb7 F7 C7", 0), ("E7 G7 A7 E7", 4), ("E7 B7 A7 A7 E7 B7 E7 B7", 4), ("F7 Bb7 F7 F7 Bb7 Bdim7 F7 D7 Gm7 C7 F7 C7", 5), ("G7 G7 G7 G7", 7),
    ]) func aVampOnSeventhsStaysOnItsFirstChord(_ chords: String, _ root: Int) throws {
        let key = try #require(ChordKeyFinder.key(ofSymbols: chords.split(separator: " ").map(String.init)))
        #expect(key.root == root && !key.minor, "\(chords): \(Chord.roots[key.root]) \(key.minor ? "minor" : "major")")
    }

    @Test func aFunkSongInTwoPartsIsInTheKeyOfItsVamp() throws {
        for (words, root) in [("Funk. Verse 8 bars: E9 E9 A9 E9. Chorus 8 bars: A9 A9 E9 E9", 4), ("Фанк. Куплет 8 тактов: E9 E9 A9 E9. Припев 8 тактов: A9 A9 E9 E9", 4), ("hip-hop, chords: C7 C7 F7 C7", 0)] {
            for seed in 1...3 {
                var base = TrackBrief(); base.seed = UInt32(seed)
                let read = try base.suggesting(words)
                #expect(read.root == root && !read.minor, "\(words) \(seed): \(Chord.roots[read.root]) \(read.minor)")
            }
        }
    }

    @Test func transposedChordsAreInTheTransposedKey() throws {
        for symbols in [["C", "G", "Am", "F"], ["Am", "F", "C", "G"], ["Dm7", "G7", "Cmaj7"], ["C", "Bb", "G", "Ab"], ["Am", "Dm", "E7", "Am"], ["E9", "E9", "A9", "E9"], ["Am", "Bb", "Am", "Bb"], ["E5", "G5", "A5", "E5"]] {
            let chords = try symbols.map { try Chord.parse($0) }, key = try #require(ChordKeyFinder.key(of: chords))
            for step in 1..<12 {
                let moved = chords.map { Chord(root: ($0.root + step) % 12, quality: $0.quality, customIntervals: $0.customIntervals) }   // E5 is written with its intervals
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

    /// "In minor" without a note: the chords give the note, the words the mode.
    @Test(arguments: [
        ("Song in minor. Verse 8 bars: Am F C G. Chorus 8 bars: F G C C.", 9, true),
        ("Песня в миноре. Куплет 8 тактов: Am F C G. Припев 8 тактов: F G C C.", 9, true),
        ("Song in minor. Verse 8 bars: Em C G D. Chorus 8 bars: C D G G.", 4, true),
        ("Song in minor. Verse 8 bars: Dm Bb F C. Chorus 8 bars: Bb C F F.", 2, true),
        ("Song in major. Verse 8 bars: Am F C G. Chorus 8 bars: Am F C G.", 0, false),
        ("A song with major sevenths. Verse 8 bars: Am7 Fmaj7 Dm7 E7. Chorus 8 bars: Am7 Fmaj7 Dm7 E7.", 9, true)
    ]) func aModeInTheWordsStaysWhenTheyNameNoNote(_ words: String, _ root: Int, _ minor: Bool) throws {
        for seed in 1...3 {
            let form = try #require(try TrackBrief.offlineCreationRequest(words, seed: UInt32(seed)))
            #expect(form.root == root && form.minor == minor, "\(words) \(seed): \(Chord.roots[form.root]) \(form.minor)")
        }
    }

    @Test(arguments: [
        ("House in minor; chords: Dm Bb F C", 2, true), ("Хаус в миноре; аккорды: Dm Bb F C", 2, true), ("House in major; chords: Dm Bb F C", 5, false),
        // Two chords with a major fourth step: the home is a chord that is played.
        ("House in minor; chords: Am D Am D", 9, true), ("House in minor; chords: Dm7 G7 Dm7 G7", 2, true), ("Хаус в миноре; аккорды: Gm C", 7, true),
        ("House in minor; chords: Em A", 4, true), ("House in minor; chords: C G Am F", 9, true), ("House in minor; chords: A5 F5 C5 G5", 9, true)
    ])
    func aSketchNamesTheModeAndItsChordsTheNote(_ words: String, _ root: Int, _ minor: Bool) throws {
        let read = try TrackBrief().suggesting(words)
        #expect(read.root == root && read.minor == minor, "\(words): \(Chord.roots[read.root]) \(read.minor)")
    }

    @Test func aModeIsNoKindOfChord() {
        for words in ["in minor", "a minor song", "песня в миноре", "минорная тема", "минор"] { #expect(ChordKeyFinder.mode(in: words) == true, "\(words)") }
        for words in ["a happy tune in major", "в мажоре"] { #expect(ChordKeyFinder.mode(in: words) == false, "\(words)") }
        for words in ["with major sevenths", "minor 7 chords", "major-seventh pads", "минорный септаккорд", "majority", "the Ursa Majoris", "тихая песня"] {
            #expect(ChordKeyFinder.mode(in: words) == nil, "\(words)")
        }
    }

    /// The app has no Dorian key: two chords round and round are in the key that holds all their notes.
    @Test(arguments: [("Am D Am D", 7, false), ("Dm7 G7 Dm7 G7", 0, false), ("Em A Em A", 2, false)])
    func aDorianPairIsInTheMajorKeyWithItsNotes(_ chords: String, _ root: Int, _ minor: Bool) throws {
        let symbols = chords.split(separator: " ").map(String.init), key = try #require(ChordKeyFinder.key(ofSymbols: symbols))
        #expect(key.root == root && key.minor == minor, "\(chords): \(Chord.roots[key.root])")
        let scale = Set((key.minor ? ChordKeyFinder.minorScale : ChordKeyFinder.majorScale).map { ($0 + key.root) % 12 })
        for chord in try symbols.map({ try Chord.parse($0) }) {
            #expect(Set(chord.effectiveIntervals.map { ($0 + chord.root) % 12 }).isSubset(of: scale), "\(chords)")
        }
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
