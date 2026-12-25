import Testing
@testable import MusicDomain

/// 85 · Requests the words were known to be misread in: a tempo counted in beats a minute, a new song taken for a change of the open one, and «до»,
/// which is a note and also "to".
@Suite struct Build85WordsTests {
    // MARK: Beats a minute

    static let beats = [("92 удара в минуту", 92), ("91 удар в минуту", 91), ("104 удара/мин", 104), ("104 удара / мин", 104), ("в минуту 92 удара", 92), ("120 ударов в минуту", 120), ("120 ударов", 120),
                        ("88 уд. в минуту", 88), ("96 уд/мин", 96), ("96 beats per minute", 96), ("96 beats a minute", 96), ("96 bpm", 96)]

    @Test(arguments: beats) func beatsAMinuteAreTheTempo(_ words: String, _ tempo: Int) throws {
        #expect(MusicStyleProfile.spelledTempo("хаус, " + words) == tempo)
        #expect(try TrackBrief().suggesting("хаус, " + words).tempo == tempo)
        #expect(try TrackBrief().suggesting("спокойный хип-хоп бит " + words + " в ля миноре").tempo == tempo)
    }

    /// In a song of parts the tempo is the musician's own, and a workout does not take its place.
    @Test(arguments: beats) func beatsAMinuteAreTheTempoOfASongForm(_ words: String, _ tempo: Int) throws {
        for style in ["Хаус", "Хаус для тренировки"] {
            let brief = try TrackBrief().suggesting(style + ", " + words + ". Часть A — 8 тактов: Dm Bb F C. Часть B — 8 тактов: Gm Dm.")
            #expect(brief.tempo == tempo, "\(style)")
            #expect(brief.songForm?.proposedTempo == false, "\(style)")
        }
    }

    /// Chillhop and ambient forms read the tempo wherever it stands.
    @Test(arguments: beats) func beatsAMinuteAreTheTempoOfAnArrangedForm(_ words: String, _ tempo: Int) throws {
        for text in ["Чиллхоп, " + words + ". Часть A 16 тактов, аккорды Dm Bb F C. Часть B арпеджио этих аккордов.", "Чиллхоп. Часть A 16 тактов, аккорды Dm Bb F C. Часть B арпеджио этих аккордов. " + words] {
            let brief = try TrackBrief().suggesting(text)
            #expect(brief.tempo == tempo, "\(text)")
            #expect(brief.songForm?.arrangement == .chillhop && brief.songForm?.proposedTempo == false, "\(text)")
        }
    }

    @Test(arguments: ["300 ударов в минуту", "300 удара в минуту", "20 удара/мин", "в минуту 300 ударов", "300 bpm"]) func aTempoOutOfRangeIsRefused(_ words: String) {
        #expect(MusicStyleProfile.spelledTempo("хаус, " + words) == nil)
        #expect(throws: TrackBriefError.self) { try TrackBrief().suggesting("хаус, " + words) }
        #expect(throws: TrackBriefError.self) { try TrackBrief().suggesting("Хаус, " + words + ". Часть A — 8 тактов: Dm Bb F C. Часть B — 8 тактов: Gm Dm.") }
        #expect(throws: TrackBriefError.self) { try TrackBrief().suggesting("Чиллхоп, " + words + ". Часть A 16 тактов, аккорды Dm Bb F C. Часть B арпеджио этих аккордов.") }
    }

    /// Strokes that are counted and no tempo.
    @Test(arguments: ["хаус, 92 удара", "хаус, 64 удара в миноре", "хаус, 3 удара бочки в такте"]) func strokesAreNoTempo(_ text: String) throws {
        #expect(MusicStyleProfile.spelledTempo(text) == nil)
        #expect((110...140).contains(try TrackBrief().suggesting(text).tempo))
    }

    // MARK: A number beside the key

    @Test func theTempoAfterTheKeyPlays() {
        var brief = BackingBrief(style: "drum and bass, G minor, 174", keepKeyAndTempo: false, form: .free)
        for variation in 0..<4 {
            brief.variation = variation
            #expect(RulesBackingComposer.plan(brief, project: Project(name: "Blank")).tempo == 174, "\(variation)")
        }
    }

    /// A number in a name, or counting something, is no tempo.
    @Test(arguments: ["house 808 A minor", "jazz, opus 64 in C minor", "house, first 64 G minor bars", "techno, bars 1 to 64 in A minor", "house 128 bars in A minor",
                      "synthwave track, Highway 85 in D minor", "a blues like Route 66 in A minor", "punk like Blink 182 in A minor", "a rock song like Haircut 100 in G"]) func aNumberInANameIsNoTempo(_ text: String) {
        #expect(MusicStyleProfile.spelledTempo(text) == nil)
    }

    @Test(arguments: [("techno, 130 bpms", 130), ("техно, 130 бпмов", 130), ("бум-бэп на 90 бпме", 90), ("house 120 beats per minutes", 120), ("техно, 130 удара в минту", 130)]) func endingsAndSlipsAreReadToo(_ text: String, _ tempo: Int) {
        #expect(MusicStyleProfile.spelledTempo(text) == tempo)
    }

    @Test func aFewStrokesInAMinuteAreNoTempo() throws {
        #expect(MusicStyleProfile.spelledTempo("хаус, в минуту 4 удара гонга") == nil)
        _ = try TrackBrief().suggesting("хаус, в минуту 4 удара гонга")
    }

    @Test(arguments: ["из ля минора и до минора", "сочини песню, аккорды из ля минора и до минора"]) func twoKeysAreBothNamed(_ text: String) {
        #expect(NamedKey.all(in: text) == [NamedKey(root: 9, minor: true), NamedKey(root: 0, minor: true)])
    }

    // MARK: A new song

    @Test(arguments: [
        "песня без барабанов до припева", "Сделай песню без барабанов до припева", "сделай песню без баса и барабанов до второго припева", "Сделай спокойный трек без барабанов до припева", "хочу песню без ударных до дропа",
        "a song without drums until the chorus", "make a song without drums until the chorus", "a song without drums before the chorus", "make a song without drums before the chorus", "make a song with no drums until the chorus",
        "сделай кавер на Hallelujah", "кавер на Hallelujah", "сделай кавер на Metallica", "сделай джазовый кавер на «Кукушку»", "сочини кавер на песню Hallelujah", "сделай кавер-версию Hallelujah", "сделай кавер на песню Кино «Группа крови»",
        "make a cover of Hallelujah", "a cover of Hallelujah", "a jazz cover of Metallica", "make a cover version of the song Hallelujah", "please make an acoustic cover of the Beatles",
        "make a 32 bar loop of deep house", "make a 32-bar loop of deep house", "make a loop of deep house", "make a 32 bar deep house loop", "сделай луп дип-хауса на 32 такта", "сделай луп в стиле дип-хаус",
    ]) func aNewSongIsNoEdit(_ text: String) throws {
        #expect(AssistantRoute.isNewSong(text))
        let song = try AssistantRouteTests.song()
        #expect(AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) == .composer)
    }

    @Test(arguments: [
        "убери барабаны до припева", "без барабанов до припева", "сделай песню без барабанов", "сделай песню без барабанов в куплете", "сделай эту песню без барабанов до припева", "сделай песню тише до припева", "сделай песню без барабанов до припева тише", "сделай песню без изменений до припева", "сделай трек без барабанов до припева",
        "make the song without drums until the chorus", "this song without drums before the chorus", "remove the drums until the chorus", "add a fill before the chorus", "make the track with a break before the chorus",
        "сделай кавер на эту песню", "сделай кавер этой песни", "сделай кавер на припев", "сделай кавер", "make a cover of this song", "make a cover of the chorus", "make a cover of my track", "make a cover of it", "cover the drums with reverb", "add a cover of strings",
        "loop bars 1-4", "make a loop of the chorus", "make a loop of bars 1-4", "make a four bar loop", "I need a loop of the song", "make a drum loop for practice", "make a loop of this house track", "make a loop of rock drums", "make a loop of bass", "make a 4 bar bass loop", "make a loop of house in the chorus", "make a loop of bars 1-4 of the house track", "make a cover of the second verse", "сделай луп баса", "make a 4 bar techno drum loop",
        "make a cover of what I just played", "make a cover of what we have", "make a jazz cover of what's playing now", "make a cover of everything", "сделай кавер на то, что играет сейчас", "сделай кавер на неё",
        "make a cover of Chorus", "make a cover of Verse 2", "сделай кавер на Припев", "СДЕЛАЙ КАВЕР НА ПРИПЕВ", "make a loop of track 3", "make a loop of tracks 1 and 2",
        "make a track without drums in bars 5-8", "make a song without drums in bars 1-4", "make a track without bass in the bridge", "make a song without the fill before the last chorus",
        "сделай песню без барабанов до припева, бас оставь как есть", "сделай песню без барабанов до припева, остальное не трогай", "сделай песню без пианино до второго куплета, аккорды не меняй",
        "make a cover of the Chorus", "make a cover of the song I just played", "make a cover of the chorus in Am", "make a cover of the riff in the style of Metallica", "MAKE A COVER OF THE CHORUS", "make a cover of Verse 2 on piano",
        "make a cover of last take", "make a cover of bars 1 to 8", "I'm making a cover of Creep, add strings to the chorus", "делаю кавер на Кукушку, сделай бас громче", "сделай кавер на припев в стиле Metallica", "сделай кавер в Am",
        "make a cover of A section", "im doing a cover of Wonderwall can you make the bass quieter", "делаю кавер на Кукушку добавь виолончель в куплет", "пусть звучит как кавер на Rammstein", "сделай мой трек без баса до дропа", "сделай луп хаус на 5 такте", "make a loop of reggae skank",
        "сделай кавер на синтезаторе", "сделай кавер на последнюю запись", "сделай кавер на английском", "сделай кавер на 16 тактов",
        "make a loop of techno under my guitar", "make a 4 bar jazz loop for the drums", "make a 4 bar house loop with the same chords", "сделай луп в стиле джаз из припева", "сделай луп техно на фоне", "сделай луп хаус вместо припева",
        "make a second guitar track without palm mutes before the chorus", "начни песню без барабанов до припева", "сделай песню без барабанов до припева остальное не трогай", "сделай песню без моей гитары до припева",
        "не нравится песня без барабанов до припева", "пусть песня без барабанов до припева", "сделай песню без баса до припева а потом добавь его",
        "loop the deep house part", "сделай луп припева", "сделай луп из первых четырёх тактов", "зацикли такты 1–4",
    ]) func anEditStaysAnEdit(_ text: String) throws {
        #expect(!AssistantRoute.isNewSong(text))
        let song = try AssistantRouteTests.song()
        #expect(AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) != .composer)
    }

    @Test func aSongLikeACoverStaysANewSong() {
        #expect(AssistantRoute.isNewSong("a song in the style of the cover of Hurt by Johnny Cash"))
    }

    // MARK: «До» is "to" and a note

    @Test(arguments: ["от мажора до минора", "переход от мажора до минора", "из мажора до минора", "от минора до мажора", "от мажора и до минора"]) func fromMajorToMinorNamesNoKey(_ text: String) {
        #expect(NamedKey.all(in: text).isEmpty)
        #expect(SongEditParser.namedKey(AssistantRoute.words(text)) == nil)
    }

    @Test(arguments: [("от ля мажора до до минора", [NamedKey(root: 9, minor: false), NamedKey(root: 0, minor: true)]),
                      ("от до минора до соль мажора", [NamedKey(root: 0, minor: true), NamedKey(root: 7, minor: false)]),
                      ("из ля мажора в до минор", [NamedKey(root: 9, minor: false), NamedKey(root: 0, minor: true)]), ("лоу-фай, до минор", [NamedKey(root: 0, minor: true)]), ("в до миноре", [NamedKey(root: 0, minor: true)]),
                      ("песня до мажор", [NamedKey(root: 0, minor: false)]), ("тональность до минора", [NamedKey(root: 0, minor: true)]), ("ля мажор, до минор", [NamedKey(root: 9, minor: false), NamedKey(root: 0, minor: true)])])
    func theNoteDoStaysAKey(_ text: String, _ keys: [NamedKey]) {
        #expect(NamedKey.all(in: text) == keys)
    }
}
