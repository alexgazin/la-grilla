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

    /// A whole piece of music, described in as many words as it takes: adjectives with "and" or a comma, a style with "and" in its name, a bare style,
    /// a part or a property that belongs to the new song («песню с тихим вступлением»).
    static let pieces = [
        "make a slow and sad song", "make a happy, sunny pop song", "make a dark and heavy techno track", "make a drum and bass track", "a drum and bass track at 174", "write a rock and roll song",
        "create a rhythm and blues ballad", "make a long, slowly building ambient track", "create melodic techno", "compose a short and gentle piano piece", "write a blues shuffle in E", "compose a tango",
        "make a song with a quiet intro and a loud ending", "make a track with a big chorus", "make an upbeat indie rock track with a catchy hook", "make a melodic techno track", "write a song with verse, chorus and bridge",
        "make a track without drums", "make a three-minute pop song", "a backing track for a guitar solo", "music for a meditation video", "write an intro for my podcast", "I need background music for a podcast",
        "make a metal song with a clean guitar intro", "a house track that builds slowly", "a slow, dreamy waltz in G", "write a lullaby for my son",
        "сделай медленную и грустную песню", "сделай весёлую, солнечную поп-песню", "сделай тёмный и тяжёлый техно-трек", "сделай драм-н-бейс на 174", "напиши рок-н-ролл", "создай мелодичный хаус",
        "сочини короткую и нежную пьесу для пианино", "сделай песню с тихим вступлением и громкой концовкой", "сделай трек с большим припевом", "напиши песню с куплетом, припевом и бриджем",
        "хочу джазовый вальс со щётками и контрабасом", "минусовка для гитарного соло", "музыка для медитации", "нужна фоновая музыка для подкаста", "сочини танго", "напиши колыбельную для сына",
        "сделай метал с чистым гитарным вступлением", "хаус-трек, который медленно раскачивается", "давай напишем балладу", "новая песня: акустическая гитара и мягкие барабаны",
        // A style that is described, what the music is for, and a wish that comes before the request.
        "a slow blues in A for guitar practice", "deep house with a jazzy piano", "something between jazz and hip-hop", "make music to fall asleep to", "I want to play along, I need a backing track", "I'd like to jam on handpan, create a slow groove",
        "спокойный эмбиент с хэндпаном и флейтой", "сделай интро для подкаста", "сделай музыку чтобы уснуть", "хочу подыграть на хэндпане, сделай подложку", "Хочу спеть. Сделай минус в ля миноре", "придумай мне джазовый стандарт",
        // The examples of the review, a hit, a model named by its player, and one instrument that is the song.
        "make a rock and roll song", "make a sad, slow song", "make a big, bold orchestral song", "make a very long slow sad piano song", "compose solo piano jazz", "compose bass music", "write vocal trance", "create drum and bass", "write bass-heavy techno",
        "write a summer hit with a big chorus", "make a beat with the drums of Bonham", "I want a calm piano track", "I need a guitar track like Santana", "I want a track for handpan and flute", "I'd like a calm track", "сочини мелодичный техно", "нужен трек для хэндпана и флейты",
    ]

    /// A part of the open song, one of its lines, or a property: tempo, key, length, ending, loudness.
    static let changes = [
        "beat for the chorus", "a beat for bars 5 to 8", "music for the intro", "backing for the second verse", "I want a softer beat in the bridge", "a different groove in verse 2", "in the chorus I want a four on the floor beat",
        "give me a new bass line", "make a bass track", "make a solo for the sax", "write a new melody for the chorus", "I need a fill before the chorus", "generate a bass line for this track", "write a hook for the chorus",
        "I want a faster tempo", "a slower tempo", "I want a lower key", "I'd love a key change before the final chorus", "I want the song to be shorter", "make this track two minutes long", "I want a longer intro",
        "give the track a proper ending", "I'd like a better ending", "compose an ending for the song", "create a new intro", "the tune needs a bridge", "make a better mix", "I want a new mix of the song", "master the track for streaming",
        "change the groove to a shuffle", "make the beat of the chorus more complex", "write the second half of the song", "I want new chords",
        "хочу другой бит в припеве", "бит для тактов 5–8", "музыка для бриджа", "подложка для второго куплета", "сделай бит для припева", "другой грув во втором куплете", "в припеве хочу прямую бочку",
        "дай новую партию баса", "сделай дорожку баса", "сделай соло для саксофона", "напиши новую мелодию для припева", "нужна сбивка перед припевом", "напиши хук для припева",
        "хочу темп побыстрее", "темп помедленнее", "хочу другую тональность", "переведи песню в ми минор", "хочу песню покороче", "сделай песню в два раза длиннее", "хочу вступление подлиннее",
        "нужна нормальная концовка", "придумай концовку для песни", "сделай в конце песни затухание", "создай новое вступление", "песне нужен бридж", "сделай микс получше", "сделай мастеринг трека",
        "смени грув на шаффл", "сделай бит припева сложнее", "сочини вторую половину песни", "хочу другие аккорды в куплете",
        "write an intro for the song", "rock in the second half", "jazz in the chorus", "I want to sing here, make the backing quieter", "I want to record vocals, make the intro longer", "I want to hear the chorus, make it louder",
        "сделай интро", "рок во второй половине", "хочу спеть здесь, сделай аккомпанемент тише", "хочу записать вокал в припеве, сделай его тише", "сделай трек чтобы качал",
        // The examples of the review, one more track, and a beat whose words name a part.
        "I need a stronger beat in the verse", "give me a different beat in the chorus", "I want a bass track", "I want a longer song", "нужен бит для припева", "сделай концовку песни", "сделай треку нормальный бас", "сделай темп трека 90",
        "I need a second guitar track", "I want a string track", "we need a brass track too", "I'd like a choir track", "give me a track for the second guitar", "give me a new track for vocals", "дай трек для второй скрипки",
        "I want a beat with claps in the chorus", "give me a beat with the kick of the first verse", "хочу бит с шейкером во втором куплете",
    ]

    /// The form of a new piece told in a clause or with a place: "a track that builds to a drop", «песня с хором в припеве».
    static let formed = [
        "make a house track that builds to a big drop", "make a song that goes from a quiet verse to a loud chorus", "write a ballad that explodes in the last chorus", "make a track that fades out at the end", "create a song in verse-chorus form",
        "make a rock song that has a guitar solo after the second chorus", "make a rock song with a guitar solo after the second chorus", "make a pop song in which the chorus is loud and the verses are quiet", "make a jazz tune whose bridge goes to another key",
        "make a lo-fi beat that fades at the end", "make a techno track which gets faster and faster", "make a waltz in three parts", "make a tune in ABA form", "a slow song that speeds up at the end", "make a chill track for the end of the day",
        "сделай трек который нарастает к финалу", "сделай песню, в которой куплет тихий, а припев громкий", "сделай песню в которой куплет тихий а припев громкий", "сделай трек с хэндпаном в начале", "сделай песню с гитарным соло в середине",
        "сделай песню из двух куплетов и припева", "сделай песню с хором в припеве", "сделай вальс из трёх частей", "сделай песню в форме AABA", "сделай трек для начала дня", "сделай музыку для начала занятия йогой", "напиши песню с паузой перед последним припевом",
        // Words with the ending of a verb that are none, praise that describes, and another song.
        "очень грустный трек", "фанки трек с духовыми", "осень, трек с дождём", "синти трек на 110", "забацай трек для вечеринки", "спокойный трек без барабанов", "a beautiful song about rain", "a nice jazz track for dinner", "крутой трек для вечеринки",
        "a sad song, piano and strings", "спокойный трек, хэндпан и флейта", "a calm track about rain. Use handpan and cello.", "another song", "one more song please", "другая песня", "how about a slow blues in A", "how about a new song", "как насчёт нового трека", "как насчёт медленного блюза",
    ]

    /// A verb this reader was never taught, and a remark about what plays with the change behind it.
    static let remarks = [
        "оживи песню", "прокачай трек", "доделай песню", "подправь трек", "зацикли трек", "проиграй песню", "останови песню", "перезапиши трек", "начни песню с баса", "дополни песню", "обрежь песню", "прокачай музыку", "причеши трек", "раскрась бит",
        "взбей бит", "растормоши песню", "можно оживить трек", "давай прокачаем трек", "помоги доделать песню", "немного оживи трек", "давай добьём трек", "хочется встряхнуть бит", "jazz up song", "polish track",
        "Крутой трек, убери барабаны", "Хорошая песня, а можно без барабанов", "Классный трек. Добавь струнные.", "Отличная песня! Теперь сделай припев громче", "Грустная песня, сделай веселее", "Медленная песня, ускорь до 100", "спасибо, отличный трек",
        "Скучный трек, раскачай его", "Отличный трек, только барабаны громковаты", "Песня супер, добавь ещё один припев", "Грустная песня получилась, сделай веселее", "A sad song. Make it happier.", "Nice backing track, less bass", "Great track, add strings",
        "Great beat, slow it down", "Wonderful song, but the drums are too loud", "Decent song, needs a better ending", "Slow song. Make it faster.", "отличный бит", "great song",
        // The form of the open song.
        "make the track fade out at the end", "make the song build to a big drop", "сделай трек с паузой перед вторым припевом", "сделай песню с барабанами только в припеве", "сделай трек к концу громким", "пусть трек нарастает к финалу", "сделай бит с хлопками в припеве",
        "how about less bass", "how about a slower track", "как насчёт припева погромче", "how do I export a song", "почему трек тихий", "another track with percussion", "второй трек с перкуссией",
    ]

    @Test func theFormOfANewPieceMayNameItsParts() throws {
        let song = try AssistantRouteTests.song(), wrong = Self.formed.filter { text in AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) != .composer }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func anUnknownVerbOrARemarkIsAboutTheOpenSong() throws {
        let song = try AssistantRouteTests.song(), wrong = Self.remarks.filter { text in AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) == .composer }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func aWholePieceIsANewSong() throws {
        let song = try AssistantRouteTests.song(), wrong = Self.pieces.filter { text in AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) != .composer }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func aPartALineOrAPropertyChangesTheOpenSong() throws {
        let song = try AssistantRouteTests.song(), wrong = Self.changes.filter { text in AssistantRoute.route(text, project: song, selectedSectionID: song.sections[0].id) == .composer }
        #expect(wrong.isEmpty, "\(wrong)")
        #expect(Self.changes.filter(AssistantRoute.isNewSong) == [])
    }

    /// An edit stays one over a song with nothing in it too, and a question stays a question: only words that describe music are the new song.
    @Test func anEmptySongTakesEdits() throws {
        let blank = Project(name: "Blank"), part = blank.sections[0].id
        let edits = ["add strings", "put a hang here", "add a kick on every beat", "set the key to D minor", "what can you do", "how do I record my voice", "make it 6/8", "use a rhodes for the chords", "add a verse and a chorus",
                     "add a piano", "add a guitar", "add a pad", "add a clap on 2 and 4", "add hi-hats on the offbeats", "put a clap on two and four", "rename the part to Intro", "поставь хэндпан на аккорды", "добавь струнные",
                     // One line asked for with a wish, and a pattern of the drums.
                     "I want strings", "хочу бас", "give me a kick", "I need a piano", "kick on every beat, claps on two and four", "бочка на каждую долю",
                     "добавь пианино", "добавь бочку на каждую долю", "поменяй тональность на ре минор", "что ты умеешь", "как записать голос", "поставь хэндпан", "добавь куплет 8 тактов", "beat for the chorus", "бит для припева",
                     // Said of a song that is there, or of a place in it.
                     "it's too fast", "it needs a bass", "this is louder than I want", "это звучит скучно", "это слишком быстро", "in 6/8", "in A minor", "в ля миноре", "на 90 bpm", "in the intro add a pad", "в припеве громче", "Классный трек. Добавь струнные.", "A sad song. Make it happier."]
        #expect(edits.filter { AssistantRoute.route($0, project: blank, selectedSectionID: part) == .composer } == [])
        let songs = ["I want a handpan and a flute, calm", "I'd like strings and piano, slow and sad", "I need soft drums, a warm bass and a dreamy guitar", "хочу хэндпан и флейту, спокойно", "хочу грустное пианино", "808 kicks, dark trap",
                     "calm handpan and bansuri", "dark techno", "something warm for a rainy evening", "a night drive through the city, neon and bass", "funky and bright, 105 bpm", "make a slow and sad song", "epic trailer music",
                     "спокойный хэндпан и бансури", "мрачное техно", "что-нибудь тёплое на дождливый вечер", "медитация с поющими чашами", "it's a birthday song for my mum", "this is a song about my grandmother", "this is going to be a slow tango", "it is a rainy day, calm piano", "это песня про мою бабушку", "на улице дождь и мне грустно",
                     "в начале струнные, в конце гонг", "at the start a handpan, then a cello, at the end silence", "in a smoky bar, sax and brushes", "у меня хэндпан в ре курд, хочу поджемить", "в стиле Rammstein", "slow blues in E", "красивая песня", "мягкие барабаны, тёплый бас, мечтательная гитара", "минусовка для вокала"]
        #expect(songs.filter { AssistantRoute.route($0, project: blank, selectedSectionID: part) != .composer } == [])
        // The quick examples with a plan on this iPhone are offered there as before.
        for text in ["make it jazzier", "house sketch at 124 BPM", "сделай джазово", "хаус-эскиз 124 BPM"] {
            #expect(AssistantRoute.route(text, project: blank, selectedSectionID: part) != .composer, "\(text)")
        }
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
