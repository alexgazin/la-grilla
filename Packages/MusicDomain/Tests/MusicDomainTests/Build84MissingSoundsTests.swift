import Foundation
import Testing
@testable import MusicDomain

/// 84 · A kanun, an oud, a lap steel, a felt piano: the library has none of them. The words were dropped without a word, and an answer that
/// named one left the chords on the simple built-in voice. The nearest recording plays and the notes name both (`MissingSounds`).
@Suite struct Build84MissingSoundsTests {
    // MARK: The table

    @Test func everyStandInIsARecordingOfTheApp() throws {
        for sound in MissingSounds.table {
            let entry = try #require(InstrumentCatalog.shipped.entry(sound.standIn), "\(sound.standIn)")
            #expect(entry.core != nil, "\(sound.standIn) plays before any pack is installed")
            for name in sound.names {
                let words = name.replacingOccurrences(of: "*", with: "").split(separator: " ").map(String.init)
                #expect(MissingSounds.match(words[0], next: words.count > 1 ? words[1] : "")?.sound == sound, "\(name)")
                #expect(MissingSounds.named(words.joined(separator: "-"))?.standIn == sound.standIn, "\(name)")
            }
        }
        #expect(Set(MissingSounds.table.map(\.note)).count == MissingSounds.table.count)
    }

    @Test func everyNoteIsTranslated() throws {
        for language in ["en", "ru"] {
            let url = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/\(language).lproj/WholeSong.strings")
            let table = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
            for note in MissingSounds.table.map(\.note) + NamedTextures.natureNotes { #expect(table[note]?.isEmpty == false && (language == "en") == (table[note] == note), "\(language): \(note)") }
        }
    }

    // MARK: The words of a request

    static let requests: [(words: String, sound: String, note: String)] = [
        ("kanun and strings, slow", "psaltery", "No kanun in the library — the psaltery plays"), ("канун и струнные, медленно", "psaltery", "No kanun in the library — the psaltery plays"),
        ("oud and violin", "nylon-guitar-v2", "No oud in the library — the nylon guitar plays"), ("уд и скрипка", "nylon-guitar-v2", "No oud in the library — the nylon guitar plays"),
        ("sitar and handpan", "strumstick", "No sitar in the library — the strumstick plays"), ("хэндпан с ситаром", "strumstick", "No sitar in the library — the strumstick plays"),
        ("fretless bass and handpan", "bass-flatwound", "No fretless bass in the library — the flatwound bass plays"), ("безладовый бас и хэндпан", "bass-flatwound", "No fretless bass in the library — the flatwound bass plays"),
        ("lap steel guitar and piano", "electric-clean", "No lap steel in the library — the clean electric guitar plays"), ("лэп-стил и пианино", "electric-clean", "No lap steel in the library — the clean electric guitar plays"),
        ("felt piano and cello", "upright-piano", "No felt piano in the library — the upright piano plays"), ("фетровое пианино и виолончель", "upright-piano", "No felt piano in the library — the upright piano plays"),
        ("tombak and handpan", "kit-frame-drums", "No tombak in the library — a darbuka and frame drums play"), ("даф и хэндпан", "kit-frame-drums", "No daf in the library — frame drums and a tambourine play"),
    ]

    @Test(arguments: requests.indices)
    func theNearestSoundPlaysAndTheNotesSaySo(_ row: Int) throws {
        let request = Self.requests[row], note = WholeSongStrings.t(request.note)
        for variation in [0, 3, 6] {
            let result = try Build84HandDrumsTests.song(request.words, variation: variation, packs: variation == 3 ? Build84HandDrumsTests.allPacks : [])
            let playing = Set(Compiler.notes(result.project).map(\.track)), sounds = playing.map { result.project.tracks[$0].studioSound }
            #expect(sounds.contains(request.sound), "\(request.words) v\(variation): \(sounds.map { $0 ?? "-" })")
            #expect(result.repairs.filter { $0 == note }.count == 1, "\(request.words): \(result.repairs)")
        }
    }

    @Test func theWordsOfTheReferenceNameEverythingTheyLack() throws {
        for words in [Build84HandDrumsTests.english, Build84HandDrumsTests.russian] {
            for variation in [0, 5] {
                let result = try Build84HandDrumsTests.song(words, variation: variation), sounds = result.project.tracks.compactMap(\.studioSound)
                #expect(Set(sounds).isSuperset(of: ["bass-flatwound", "psaltery", "kit-frame-drums"]) && !sounds.contains { $0.contains("harp") }, "\(sounds)")
                for key in ["No fretless bass in the library — the flatwound bass plays", "No tombak in the library — a darbuka and frame drums play", "No kanun in the library — the psaltery plays"] {
                    #expect(result.repairs.contains(WholeSongStrings.t(key)), "\(key): \(result.repairs)")
                }
            }
        }
    }

    @Test func whatTheWordsRefuseDoesNotPlay() throws {
        for words in ["ballad with a piano, no kanun, no oud", "баллада с пианино, без кануна и уда", "канун Нового года, пианино", "накануне праздника, пианино"] {
            let result = try Build84HandDrumsTests.song(words)
            #expect(!result.repairs.contains { $0.contains("kanun") || $0.contains("oud") } && !result.project.tracks.contains { $0.studioSound == "psaltery" }, "\(words): \(result.repairs)")
        }
    }

    /// Refusing an oud leaves the guitar that would have played for it; the strumstick is heard as a sitar, so it goes with it.
    @Test func aRefusalTakesOnlyThatInstrumentAway() throws {
        func refused(_ words: String) -> [String] { InstrumentRequest.refused(words).map(\.id) }
        #expect(refused("flamenco with nylon guitar, no oud").isEmpty && refused("bass guitar groove, no fretless bass").isEmpty)
        #expect(refused("indian fusion, no sitar") == ["strumstick"] && refused("баллада без кануна и уда") == ["psaltery"] && refused("без ситара и балалайки") == ["strumstick", "strumstick"])
        #expect(InstrumentRequest.instruments(in: "без ударных и мандолина").map(\.id) == ["strumstick"])
        let project = try Build84HandDrumsTests.song("flamenco with nylon guitar, no oud").project
        #expect(project.tracks.contains { $0.studioSound == "nylon-guitar-v2" }, "\(project.tracks.map { $0.studioSound ?? "-" })")
    }

    /// "Lap steel guitar" is one instrument, no lap steel and an acoustic guitar.
    @Test func aNameOfTwoWordsIsOneInstrument() {
        func sounds(_ words: String) -> [String] { InstrumentRequest.instruments(in: words).map(\.id) }
        #expect(sounds("lap steel guitar, cello") == ["electric-clean", "cellos"] || sounds("lap steel guitar, cello") == ["electric-clean", "cello-solo"], "\(sounds("lap steel guitar, cello"))")
        #expect(sounds("fretless bass guitar") == ["bass-flatwound"] && sounds("ney flute") == ["concert-flute"] && sounds("felt upright piano").contains("upright-piano"))
        #expect(sounds("lute and flute").first == "nylon-guitar-v2" && sounds("flute").first == "concert-flute")
    }

    // MARK: An answer

    /// An answer names what the library lacks: every track gets a recording, and the notes say which.
    @Test func anAnswerNeverLeavesTheSimpleVoice() throws {
        var plan = Build84HandDrumsTests.answer("world-maqsum")
        plan.instruments = .init(chords: "kanun", bass: "fretless bass", melody: "Oud", drums: "tombak")
        let result = try Build84HandDrumsTests.song("a slow caravan at night", plan: plan), playing = Set(Compiler.notes(result.project).map(\.track))
        #expect(playing.allSatisfy { result.project.tracks[$0].studioSound != nil }, "\(result.project.tracks.map { "\($0.displayName): \($0.studioSound ?? "built-in")" })")
        #expect(Set(result.project.tracks.compactMap(\.studioSound)).isSuperset(of: ["psaltery", "bass-flatwound", "kit-frame-drums"]))
        for key in ["No kanun in the library — the psaltery plays", "No fretless bass in the library — the flatwound bass plays"] { #expect(result.repairs.filter { $0 == WholeSongStrings.t(key) }.count == 1, "\(key): \(result.repairs)") }
        #expect(!result.repairs.contains { $0.contains("suggested") }, "\(result.repairs)")
    }

    @Test func oneInAPartIsNamedToo() throws {
        for asked in ["lap-steel", "sitar", "duduk", "pan flute"] {
            let repair = try #require(InstrumentCatalog.repair(asked, role: .harmony), "\(asked)")
            #expect(repair.entry.id == MissingSounds.named(asked)?.standIn && InstrumentRequest.standInNote(forAsked: asked, id: repair.entry.id) != nil, "\(asked)")
        }
        // A drum is no chord instrument.
        #expect(InstrumentCatalog.repair("tombak", role: .harmony)?.entry.isKit != true && InstrumentCatalog.repair("tombak", role: .drums)?.entry.id == "kit-frame-drums")
    }

    @Test func thePromptsAskToNameWhatIsMissing() {
        for text in [ClaudeBacking.instructions, SongPlanTask.instructions] { #expect(text.contains("a kanun, a sitar, a theremin") && text.contains("say in the explanation what is missing")) }
        #expect(TrackBriefTask.instructions.contains("the app plays the nearest and says so"))
    }
}
