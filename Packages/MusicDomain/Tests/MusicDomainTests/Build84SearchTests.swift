import Foundation
import Testing
@testable import MusicDomain

/// 84 · A search for "handpan" listed pianos, guitars and a banjo before the handpan, "oud" a rock kit ("loud") and «уд» six drum sets.
@Suite struct Build84SearchTests {
    static func ids(_ query: String) -> [String] { InstrumentCatalog.search(query).map(\.id) }

    @Test(arguments: ["handpan", "Handpan", "хэндпан", "Хендпан", "hang", "ханг", "hang drum"])
    func aHandpanIsFoundAlone(_ query: String) { #expect(Self.ids(query) == ["hang"], "\(query): \(Self.ids(query))") }

    @Test(arguments: [("oud", "nylon-guitar-v2"), ("уд", "nylon-guitar-v2"), ("lute", "nylon-guitar-v2"), ("ney", "concert-flute"), ("kanun", "psaltery"), ("канун", "psaltery"), ("sitar", "strumstick"), ("ситар", "strumstick"),
                      ("fretless", "bass-flatwound"), ("безладовый бас", "bass-flatwound"), ("lap steel", "electric-clean"), ("лэп-стил", "electric-clean"), ("felt piano", "upright-piano"), ("фетровое пианино", "upright-piano")])
    func whatTheLibraryLacksShowsTheNearestWithANote(_ query: String, _ id: String) throws {
        #expect(Self.ids(query) == [id], "\(query): \(Self.ids(query))")
        let missing = try #require(MissingSounds.named(query), "\(query)")
        #expect(missing.standIn == id && InstrumentCatalog.searchNote(query) == WholeSongStrings.t(missing.note), "\(query)")
    }

    @Test func everyMissingInstrumentIsFoundByItsNames() {
        for sound in MissingSounds.table {
            for name in sound.names where !name.contains("*") { #expect(Self.ids(name).contains(sound.standIn), "\(name): \(Self.ids(name))") }
        }
        // A theremin has its nearest sound now (the solo violin); nothing stands in for a kazoo.
        #expect(InstrumentCatalog.searchNote("piano") == nil && InstrumentCatalog.searchNote("handpan") == nil && InstrumentCatalog.searchNote("kazoo") == nil && InstrumentCatalog.searchNote("") == nil)
    }

    /// On a Russian phone the names are Russian: «уд» is no «Удары по акустической гитаре».
    @Test func aShortWordStartsAWordOfTheName() throws {
        let body = try #require(InstrumentCatalog.entry("kit-guitar-body")).searchTags
        #expect(SoundIndex.score(name: "Удары по акустической гитаре", tags: body, query: "уд") == 0 && SoundIndex.score(name: "Удары по акустической гитаре", tags: body, query: "удар") == 80)
        #expect(SoundIndex.score(name: "Flute", tags: ["flute"], query: "lute") == 0 && SoundIndex.score(name: "Hollowbody guitar", tags: [], query: "low") == 0)
        #expect(SoundIndex.matches(name: "Big rock kit", tags: ["loud"], query: "lou") && !SoundIndex.matches(name: "Big rock kit", tags: ["loud"], query: "oud"))
        // Typing the start of a word still finds it, and a bass by its short name too.
        #expect(Set(Self.ids("vio")).isSuperset(of: ["violins", "violin-solo", "violas"]) && Self.ids("sax").count == 4)
        #expect(Set(Self.ids("бас")).isSuperset(of: ["bass-finger", "upright-pizz", "contrabass", "upright-arco"]) && Set(Self.ids("bass")).isSuperset(of: ["contrabass", "upright-arco"]))
    }

    @Test func soundsAreFoundByTheWordsOfPlayers() {
        #expect(Self.ids("high gain").contains("electric-overdrive") && Self.ids("удары по корпусу") == ["kit-guitar-body"] && Self.ids("body hits") == ["kit-guitar-body"])
        #expect(Self.ids("томбак") == ["kit-frame-drums"] && Self.ids("acoustic").contains("steel-guitar") && Self.ids("акустика").contains("steel-guitar"))
    }

    /// An answer's "oud" is repaired by the same rule.
    @Test func aRepairReadsWholeWords() {
        #expect(InstrumentCatalog.repair("oud")?.entry.id == "nylon-guitar-v2" && InstrumentCatalog.repair("kazoo") == nil && InstrumentCatalog.repair("rock kit")?.entry.id == "kit-rock")
    }
}
