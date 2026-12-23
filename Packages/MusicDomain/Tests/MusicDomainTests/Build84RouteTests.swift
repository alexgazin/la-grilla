import Testing
@testable import MusicDomain

/// 84 · What is typed to the Assistant over an open song: a request for a new song opens the composer, everything else changes the open one.
/// «Сделай подложку под хэндпан» and "a track like Korn" used to rewrite the first four bars of the song that was open.
@Suite struct Build84RouteTests {
    @Test(arguments: [
        "подложка под хэндпан, спокойная, ре минор", "сделай подложку под хэндпан", "напиши подложку, хэндпан соло поверх", "дай подложку в ля миноре", "Сделай минусовку для саксофона",
        "нужна подложка под ханг в ре миноре 90 bpm", "make a backing for handpan", "backing for handpan, 6/8, calm", "handpan backing in D minor",
        "make a backing in C minor: sax, beat, double bass, marimba", "сделай подложку в до миноре: саксофон, бит, контрабас, маримба",
        "сделай как GoGo Penguin", "сделай как у Metallica", "хочу трек в духе Korn", "хочу что-то похожее на Portico Quartet", "сделай что-нибудь в духе Hang Massive",
        "write something like Portico Quartet", "make something like Portico Quartet", "a track like Massive Attack", "I want a track in the style of Bonobo",
        "сделай бит", "сделай песню про море", "сделай грустный трек", "сделай трек грустный", "дай мне бит под рэп", "сделай музыку для медитации с хэндпаном",
        "Please make a lo-fi beat", "can you write a song about rain", "Сделай трек, барабаны и бас, как у GoGo Penguin",
    ]) func aNewSongOpensTheComposer(_ text: String) throws {
        #expect(AssistantRoute.isNewSong(text))
        let song = try AssistantRouteTests.song()
        #expect(AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) == .composer)
    }

    @Test(arguments: [
        "сделай подложку тише", "подложка слишком громкая", "убери подложку в припеве", "make the backing quieter", "подложку в припеве громче",
        "сделай припев как у Metallica", "сделай припев в стиле метал", "make the chorus like Korn", "сочини припев в стиле рок", "в припеве сделай бит в стиле трэп",
        "сделай трек мрачнее", "сделай трек мрачным", "сделай трек в миноре", "сделай песню длиннее", "хочу трек погромче", "хочу, чтобы трек был громче", "I want the track louder",
        "сделай как было", "сделай как в начале", "make it like Korn", "сделай эту песню в духе Korn", "нужно больше баса в треке",
        "напиши бас в стиле фанк", "write a funky bass line", "напиши аккорды как у Radiohead", "write jazz chords", "сделай барабаны в стиле джаз", "сделай бас как у RHCP",
        "add a melody track", "add a beat in the style of trap", "add a solo in the style of Slash",
        // The tester's own requests for the chosen part (build 65).
        Build65BarEditTests.backing, Build65BarEditTests.backingEnglish, Build65BarEditTests.ambient, Build65BarEditTests.ambientEnglish, Build65BarEditTests.strict,
    ]) func aChangeOfTheOpenSongStaysOne(_ text: String) throws {
        #expect(!AssistantRoute.isNewSong(text))
        let song = try AssistantRouteTests.song()
        #expect(AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) != .composer)
    }

    /// Nothing is there to edit: words that are no command describe the song that is wanted. One line of it can still be asked for.
    @Test func anEmptySongIsComposed() throws {
        let blank = Project(name: "Blank"), part = blank.sections[0].id
        for text in ["грустное пианино, дождь за окном", "slow and warm, piano and strings", "как у Metallica"] {
            #expect(AssistantRoute.route(text, project: blank, selectedSectionID: part) == .composer, "\(text)")
        }
        #expect(AssistantRoute.route("write jazz chords", project: blank, selectedSectionID: part) == .claudeEdit(0...(blank.length / barTicks - 1)))
        #expect(AssistantRoute.route("tempo 92", project: blank, selectedSectionID: part) == .command)
        let song = try AssistantRouteTests.song()
        #expect(AssistantRoute.route("грустное пианино, дождь за окном", project: song, selectedSectionID: song.sections[0].id) != .composer)
    }
}
