import Foundation
import Testing
@testable import MusicDomain

/// 84 · A key the words name is the key of the new song, in the sketch, the song form and the offline composer: "handpan backing in D minor" used to come out
/// in C major. "In a minor key" names no note, and the chords the words write give it.
@Suite struct Build84NamedKeyTests {
    @Test(arguments: [
        ("in D minor", 2, true), ("в до миноре", 0, true), ("B flat minor", 10, true), ("си бемоль мажор", 10, false), ("фа-диез минор", 6, true), ("Eb major", 3, false), ("G natural minor", 7, true), ("ми гармонический минор", 4, true),
        ("Key F major", 5, false), ("тональность D минор", 2, true), ("House in D minor chords: Dm Gm", 2, true), ("House in D minor chords Dm Gm", 2, true), ("лоу-фай в ре миноре аккорды: Dm Gm", 2, true), ("трек в ре миноре 7 частей", 2, true), ("in D minor, 7/8", 2, true), ("in D minor 6/8", 2, true), ("Workout in D minor\nThird part: 8 bars", 2, true),
        // The note A, in any case, with nothing it could be an article of.
        ("in a minor", 9, true), ("house, a minor, 124 bpm", 9, true), ("lofi in a minor 80 bpm", 9, true), ("a sad song in a minor with strings", 9, true), ("the key of a minor", 9, true), ("House in A minor; chords: Dm", 9, true),
        ("A minor techno", 9, true), ("a love song in A major key", 9, false),
        // The letter alone, after "in" or "key".
        ("a waltz in G", 7, false), ("a tune in D min", 2, true), ("песня в d-moll", 2, true), ("cis-moll", 1, true), ("вальс, B-dur", 10, false), ("подложка, Dm, медленно", 2, true), ("lo-fi 80 bpm Am", 9, true), ("lo-fi in F#m, 80 bpm", 6, true), ("the key of Bb", 10, false), ("тональность Dm", 2, true), ("медленный блюз в ля", 9, false), ("a sad minor song in G", 7, true),
        // The key, and chords in it.
        ("House in D minor chord stabs", 2, true), ("in A minor chords", 9, true), ("лоу-фай, ля минор аккорды на родесе", 9, true),
        // A handpan is named by its tuning or by the number of its notes.
        ("handpan D minor 9, calm backing", 2, true), ("backing for handpan, F# minor 9 notes, 70 bpm", 6, true), ("подложка под хэндпан ре минор 9 нот", 2, true), ("хэндпан ре минор 9, спокойная подложка", 2, true), ("D minor, 9 notes", 2, true),
        ("backing for my D Kurd handpan", 2, true), ("подложка под хэндпан ре курд", 2, true), ("F# low pygmy", 6, true), ("backing for C# amara 9 handpan", 1, true), ("хэндпан Dm, 80 bpm", 2, true), ("a D mixolydian handpan", 2, false),
        // A note alone: the words, the chords on it, the handpan and the style tell the mode.
        ("backing for handpan in D, calm", 2, true), ("подложка под хэндпан в ре", 2, true), ("dark techno in F", 5, true), ("trap in C#, 140 bpm", 1, true), ("flamenco in A", 9, true), ("мрачное техно в ля", 9, true), ("sad piano ballad in A", 9, true),
        ("Lo-fi in A, chords: Am F C G", 9, true), ("handpan backing in D, chords: Dm Bb C Dm", 2, true), ("рок в ми, аккорды: Em C G D", 4, true), ("rock in E, chords: E A B A", 4, false), ("rock in E, chords: E5 G5 A5 E5", 4, false), ("dark techno in A major", 9, false),
        ("song in D, form AABA", 2, false),
    ]) func theWordsNameAKey(_ words: String, _ root: Int, _ minor: Bool) {
        #expect(NamedKey.first(in: words) == NamedKey(root: root, minor: minor), "\(words): \(String(describing: NamedKey.first(in: words)))")
    }

    @Test(arguments: [
        "in a minor key", "A minor key", "House. A minor mood", "a minor song with piano", "a major drop after the break", "in a minor scale", "a slow minor blues", "a sharp minor melody", "a minor chord", "in minor", "песня в миноре",
        "with major sevenths", "D minor seven", "D minor 7 in the verse", "on a D minor chord", "handpan and D minor 7 chords", "a handpan and a flute", "A handpan and a flute", "handpan, chords: Dm C Bb C",
        // The letter of a part, the key of one part, and a chord to play over.
        "AABA form, strings in B", "Two parts, A and B; drums only in B", "Part A 8 bars: Am F C G. Part B 8 bars: F G Am Am. Louder in B.", "Lo-fi. Part A: Dm7 G7 Cmaj7 Cmaj7. Part B: Fmaj7 G7 Em7 Am7. A flute only in A.", "a pop song, the last chorus in D",
        "a solo over Dm", "a song about a major city", "ре минорные аккорды на пианино", "ре минорный секстаккорд", "add a kick in bar 5", "in B section", "in C and G", "in Dsus4", "the majority", "Dm Bb F C", "Key C13",
    ]) func theWordsNameNoKey(_ words: String) {
        #expect(NamedKey.first(in: words) == nil, "\(words): \(String(describing: NamedKey.first(in: words)))")
    }

    /// The article is no note: the chords say which minor or major key it is. A written note still wins over them.
    @Test(arguments: [
        ("Lo-fi in a minor key; chords: Dm Bb F C", 2, true), ("Лоу-фай в минорной тональности; аккорды: Dm Bb F C", 2, true), ("House in a major key; chords: G D Em C", 7, false),
        ("house, a minor song; chords: Em C G D", 4, true), ("House with a minor mood; chords: Gm Eb Bb F", 7, true), ("house, a major drop after the break; chords: G D Em C", 7, false),
        ("house in minor 90 bpm; chords: Dm Bb F C", 2, true),
        ("House in A minor; chords: Dm Bb F C", 9, true), ("House in a minor; chords: Dm Bb F C", 9, true), ("House, a minor, 124 bpm; chords: Dm Bb F C", 9, true), ("House in Am; chords: Dm Bb F C", 9, true),
        ("A song in a minor key. Verse 8 bars: Dm Bb F C. Chorus 8 bars: Bb C Dm Dm", 2, true), ("a song in a minor. Verse 8 bars: Dm Bb F C. Chorus 8 bars: Bb C Dm Dm", 9, true),
    ]) func theArticleIsNoNote(_ words: String, _ root: Int, _ minor: Bool) throws {
        for seed in 1...3 {
            var base = TrackBrief(); base.seed = UInt32(seed)
            let read = try base.suggesting(words)
            #expect(read.root == root && read.minor == minor, "\(words) \(seed): \(Chord.roots[read.root]) \(read.minor)")
        }
    }

    /// An edit of the open song hears the article too: "put the chorus in a minor key" used to write the chords of A minor into any song.
    @Test func anEditReadsTheArticleToo() throws {
        func key(_ text: String) -> NamedKey? { SongEditParser.namedKey(SongEditParser.tokens(text).map(\.text)).map { NamedKey(root: $0.root, minor: $0.minor) } }
        for text in ["put the chorus in a minor key", "change this part to a minor key, darker", "in a minor mood", "a minor key for the chorus", "in a major key then louder"] { #expect(key(text) == nil, "\(text)") }
        for text in ["chorus in a minor", "in a minor, darker", "switch the verse to a minor for the last line", "in a minor 4 bars"] { #expect(key(text) == NamedKey(root: 9, minor: true), "\(text)") }
        #expect(key("in a flat major") == NamedKey(root: 8, minor: false) && key("in A minor") == NamedKey(root: 9, minor: true))
        let song = try AssistantRouteTests.song()
        #expect(!BarWords.additions("put this part in a minor key", project: song, scope: 0..<4).contains { $0.kind == "setChords" })
        #expect(BarWords.additions("put this part in C minor", project: song, scope: 0..<4).contains { $0.kind == "setChords" })
    }

    /// A dark house on major sevenths is as dark as before.
    @Test func aKindOfChordIsNoMode() throws {
        for (words, minor) in [("dark house with major sevenths", true), ("мрачный хаус на мажорных септаккордах", true), ("happy energetic house with minor sevenths", false), ("make it minor", true), ("минорный грув, 90 bpm", true)] {
            #expect(try TrackBrief().suggesting(words).minor == minor, "\(words)")
        }
        // "Major" in the sense of big, and the mode of one part.
        for words in ["House with a major drop; chords: Am F C G", "House with a major breakdown; chords: Am F C G"] { #expect(try TrackBrief().suggesting(words).minor, "\(words)") }
        for words in ["Pop; chords: C G Am F; the bridge is in minor", "House, minor bridge; chords: C G Am F", "Хаус, бридж в миноре; аккорды: C G Am F"] { #expect(try !TrackBrief().suggesting(words).minor, "\(words)") }
        #expect(ChordKeyFinder.mode(in: "a minor tune with a loud chorus") == true && ChordKeyFinder.mode(in: "a techno track with a major drop") == nil)
        // The whole song by rules keeps the mode it used to get from a note A nobody wrote.
        #expect(WholeSongPrompt.rulesPlan(WholeSongBrief(text: "a minor pop song about rain"), fixture: false).key.mode == "minor")
    }

    // MARK: The offline composer

    private func composed(_ words: String, over song: Project = Project(name: "Blank"), form: BackingBrief.Form = .free, keep: Bool = false, recent: [GenerationFingerprint] = [], variation: Int = 0) throws -> String {
        var brief = BackingBrief(mood: words, keepKeyAndTempo: keep, form: form, variation: variation)
        brief.recent = recent
        let made = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song).project
        return Chord.roots[made.keyRoot] + (made.minor ? " minor" : " major")
    }

    @Test(arguments: [
        ("handpan backing in D minor", "D minor"), ("подложка под хэндпан, спокойная, ре минор", "D minor"), ("make a lo-fi song in E minor, 80 bpm", "E minor"), ("сделай хаус в соль миноре 124 bpm", "G minor"), ("write a rock song in E major", "E major"),
        ("techno in A minor, 128 BPM", "A minor"), ("дай подложку в ля миноре", "A minor"), ("make a backing in C minor: sax, beat, double bass, marimba", "C minor"), ("медленный блюз в ми мажоре", "E major"), ("a waltz in G", "G major"),
        // Together with chords, and without a key the chords decide; a mode without a note is the relative key.
        ("lo-fi in F major, chords: Dm Bb F C", "F major"), ("lo-fi, chords: Dm Bb F C", "D minor"), ("a pop song in a minor key", "A minor"), ("рок в миноре", "A minor"),
        ("подложка под хэндпан ре минор 9 нот", "D minor"), ("backing for my D Kurd handpan", "D minor"), ("backing for handpan in D, calm", "D minor"), ("dark techno in F", "F minor"), ("lo-fi in A, chords: Am F C G", "A minor"),
        ("pop, chords: C G Am F; the bridge is in minor", "C major"),
    ]) func theOfflineComposerKeepsTheKeyInTheWords(_ words: String, _ key: String) throws {
        for variation in 0...2 { #expect(try composed(words, variation: variation) == key, "\(words) \(variation)") }
    }

    /// Without a key in the words the song picks a tonic of its own; the big drop does not make it major.
    @Test func aMajorDropIsNoKey() throws {
        for variation in 0...2 { let key = try composed("a techno track with a major drop, 128 bpm", variation: variation); #expect(key.hasSuffix("minor"), "\(variation) \(key)") }
    }

    @Test func aKeyInTheStyleFieldCountsToo() {
        let plan = RulesBackingComposer.plan(BackingBrief(style: "lo-fi in F# minor", mood: "calm", keepKeyAndTempo: false, form: .free), project: Project(name: "Blank"))
        #expect(plan.key.root == "F#" && plan.key.mode == "minor", "\(plan.key)")
    }

    /// The track builder has no reggae: with nothing but the key of the words it wrote a house sketch at 120 BPM. The composer takes such a song.
    @Test func aStyleTheTrackBuilderDoesNotKnowIsTheComposers() throws {
        for words in ["make a reggae song in G", "make a blues track in E", "make a rock song in E minor", "make a sad reggae song in G, 75 bpm", "make a waltz song in D", "make a slow song in D minor", "сделай рок трек в ми", "make a song in D minor"] { #expect(try TrackBrief.offlineCreationRequest(words) == nil, "\(words)") }
        for words in ["make a house track in G minor", "make a lo-fi beat in A minor, 80 bpm", "сделай хаус трек в ля миноре", "make a calm handpan track in D"] { #expect(try TrackBrief.offlineCreationRequest(words) != nil, "\(words)") }
        // In the builder's own field a key alone is an answer.
        #expect(try TrackBrief().suggesting("in D minor").root == 2)
    }

    /// Asked for twice, the key stays; only a key nobody named moves on from the last song's.
    @Test func theNextSongKeepsANamedKey() throws {
        var last = GenerationFingerprint(family: "folk", form: "i4 v8 c8 v8 c8 o4", tempo: 120, key: "D minor", progression: "i-IV", groove: "none", lead: "")
        for variation in 0...3 { #expect(try composed("handpan backing in D minor", recent: [last], variation: variation) == "D minor") }
        last.key = "C major"
        #expect(try composed("handpan backing", recent: [last]) != "C major")
    }

    /// A key the musician keeps, or parts that stay around the new one, are not moved by the words.
    @Test func aKeptKeyStays() throws {
        let song = try AssistantRouteTests.song(), own = Chord.roots[song.keyRoot] + (song.minor ? " minor" : " major")
        #expect(own != "D minor")
        #expect(try composed("handpan backing in D minor", over: song, keep: true) == own)
        #expect(try composed("handpan backing in D minor", over: song, form: .append) == own)
        #expect(try composed("handpan backing in D minor", over: song, form: .keep) == "D minor")
        #expect(try composed("handpan backing", over: song, form: .keep) == own)
        // Their melody is written in the old key, and stays with it.
        var sung = song
        try sung.addMelody(name: "Lead")
        let clip = try #require(sung.tracks.last?.clips.first), melody = try #require(sung.patterns.firstIndex { $0.id == clip.patternID })
        sung.patterns[melody].notes = [NoteEvent(tick: 0, duration: 960, pitch: 76, velocity: 90)]
        #expect(try composed("handpan backing in D minor", over: sung, form: .keep) == own)
    }
}
