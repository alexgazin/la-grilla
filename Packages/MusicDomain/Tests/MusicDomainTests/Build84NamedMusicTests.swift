import Foundation
import Testing
@testable import MusicDomain

/// 84 · "Manu Delago, Parasol Peak, handpan, brass" names music that lives by its drums and lists only melodic instruments: the song came
/// without a beat, and the tester asked twice where it was. Named music brings its drums, quiet music none (`NamedMusic`).
@Suite struct Build84NamedMusicTests {
    static let beatNote = InstrumentRequest.note("The answer had no beat, so the parts after the intro got one that suits the request.")
    static func hits(_ project: Project) -> Int { Build84HandDrumsTests.bars(project).values.reduce(0) { $0 + $1.count } }

    // MARK: Songs

    @Test(arguments: ["Manu Delago, Parasol Peak, handpan, brass", "Ману Делаго, Parasol Peak, хэндпан, духовые", "Portico Quartet, Ruins, handpan, saxophone", "в духе Portico Quartet, хэндпан и саксофон",
                      "Hang Massive, Once Again, handpan", "как у Hang Massive, хэндпан", "handpan with darbuka and bendir", "хэндпан, дарбука и бендир"])
    func namedMusicHasItsDrums(_ words: String) throws {
        for variation in [0, 3, 6] {
            let offline = try Build84HandDrumsTests.song(words, variation: variation, packs: variation == 3 ? Build84HandDrumsTests.allPacks : [])
            #expect(Self.hits(offline.project) > 200, "\(words) v\(variation): \(Self.hits(offline.project)) hits")
            #expect(!offline.repairs.contains(Self.beatNote), "the rules' own beat needs no note")
        }
        for variation in [1, 4] {
            // An answer that gave no part a beat: it comes in after the intro, and the notes say so.
            let answered = try Build84HandDrumsTests.song(words, variation: variation, plan: Build84HandDrumsTests.answer("none")), bars = Build84HandDrumsTests.bars(answered.project)
            #expect(bars.count >= 14 && (bars.keys.min() ?? 0) >= 1 && answered.repairs.contains(Self.beatNote), "\(words) v\(variation): \(bars.count) bars, \(answered.repairs)")
        }
    }

    @Test(arguments: ["Manu Delago, Parasol Peak, handpan, brass, no drums", "Manu Delago, Parasol Peak, хэндпан, духовые, без ударных", "quiet Manu Delago piece, handpan and brass", "тихая пьеса в духе Мануэля Делаго, хэндпан",
                      "calm handpan and strings, meditation", "handpan and bansuri flute", "хэндпан и флейта бансури", "in the style of Ludovico Einaudi, piano and cello", "колыбельная, хэндпан и арфа"])
    func quietMusicHasNone(_ words: String) throws {
        for variation in [0, 5] {
            let offline = try Build84HandDrumsTests.song(words, variation: variation), answered = try Build84HandDrumsTests.song(words, variation: variation, plan: Build84HandDrumsTests.answer("none"))
            #expect(Self.hits(offline.project) == 0 && Self.hits(answered.project) == 0, "\(words) v\(variation)")
            #expect(!answered.repairs.contains(Self.beatNote), "\(words): \(answered.repairs)")
        }
    }

    // MARK: Reading the words

    @Test(arguments: ["like Bonobo, handpan and strings", "«Треугольный сон», хэндпан, смычковые", "Riddle, 'Triangular Dream', handpan", "in the style of Snarky Puppy, handpan and trumpet", "Radiohead, Pyramid Song, piano, strings",
                      "I want something like Parasol Peak by Manu Delago with handpan and brass", "Хочу песню как Parasol Peak: хэндпан, валторна, тромбон", "Garth Stevenson, double bass, handpan", "Björk, Jóga, strings",
                      "в стиле группы Аквариум, флейта и гитара", "in the style of the band Aquarium, flute", "a song about a quiet town, Bonobo, handpan", "Manu Delago, quiet intro, handpan"])
    func aNameIsRead(_ words: String) { #expect(NamedMusic.beat(words) == true && InstrumentRequest.wantsRhythm(words), "\(words)") }

    @Test(arguments: ["handpan and bansuri flute", "Handpan And Flute For My Mother", "For Anna, handpan and strings", "Посвящается Маше, хэндпан и виолончель", "Dedicated to Anna Maria, handpan and flute", "Памяти Анны Сергеевны, хэндпан и скрипка",
                      "a song called «Тёплый вечер», хэндпан и флейта", "Low Pygmy handpan, flute", "D Kurd handpan and cello", "Celtic Minor handpan and violin", "Am G F, handpan and flute", "Dm9 Bb F C handpan strings",
                      "handpan in E Minor, strings", "Handpan and flute. Slow and warm.", "Handpan, Flute, Cello", "Хэндпан, флейта, виолончель", "Осень в Питере, хэндпан и виолончель", "Winter in Berlin, handpan and cello",
                      "нашей дочке Соне на день рождения, хэндпан и флейта", "handpan and flute, A minor, 80 BPM", "Дуэт. Хэндпан и голос", ""])
    func whatNamesNothingLeavesItToTheInstruments(_ words: String) { #expect(NamedMusic.beat(words) == nil && !NamedMusic.isNamed(words), "\(words)") }

    @Test func aQuietPieceOfALoudStyleKeepsItsBeat() {
        for words in ["quiet jazz with a saxophone", "тихий джаз", "lo-fi for sleep, handpan", "Bach, trap beat", "peaceful techno"] { #expect(InstrumentRequest.wantsRhythm(words), "\(words)") }
        for words in ["meditative handpan, Portico Quartet", "Brian Eno, handpan", "lullaby, handpan and harp"] { #expect(!InstrumentRequest.wantsRhythm(words), "\(words)") }
    }

    @Test func anAnswerWithoutABeatIsRightForSomeMusic() throws {
        for words in ["funk with rhodes and brass", "a reggae song", "рок-песня с гитарой", "handpan and cajon", "Portico Quartet, handpan"] { #expect(NamedMusic.needsBeat(words), "\(words)") }
        for words in ["a slow ballad with a piano", "ambient pads", "эмбиент с хэндпаном", "handpan and flute", "film music, strings", "jazz trio without drums", "рок без ударных", ""] { #expect(!NamedMusic.needsBeat(words), "\(words)") }
        // A style that stands on its beat gets it back; a ballad keeps the answer's silence.
        #expect(Self.hits(try Build84HandDrumsTests.song("funk with rhodes and brass", plan: Build84HandDrumsTests.answer("none")).project) > 100)
        #expect(Self.hits(try Build84HandDrumsTests.song("a slow ballad with a piano", plan: Build84HandDrumsTests.answer("none")).project) == 0)
    }
}
