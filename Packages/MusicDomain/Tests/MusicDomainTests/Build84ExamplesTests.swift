import Foundation
import Testing
@testable import MusicDomain

/// 84 · The examples of Claude's sheet start in the interface's language (they were Russian in an English app too), so
/// a phrase has to make the same thing in both.
@Suite struct Build84ExamplesTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func prompt(_ example: String, _ language: String) throws -> String {
        let url = Self.root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        let table = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
        return try #require(table["arrangement.example.\(example).prompt"], "\(example) in \(language)")
    }

    @Test(arguments: ["workout", "chillhop", "ambient"]) func anArrangementExampleMakesTheSameSongInBothLanguages(_ example: String) throws {
        let song = Project(name: "Example"), part = try #require(song.sections.first).id
        for language in ["ru", "en"] {
            #expect(AssistantRoute.route(try prompt(example, language), project: song, selectedSectionID: part) == .offlineBuilder, "\(example) in \(language)")
        }
        let ru = try #require(try TrackBrief.offlineCreationRequest(try prompt(example, "ru"), seed: 7))
        let en = try #require(try TrackBrief.offlineCreationRequest(try prompt(example, "en"), seed: 7))
        #expect(en.tempo == ru.tempo)
        #expect(en.root == ru.root)
        #expect(en.minor == ru.minor)
        #expect(en.style == ru.style)
        let one = try #require(en.songForm), other = try #require(ru.songForm)
        #expect(one.order == other.order)
        #expect(one.arrangement == other.arrangement)
        #expect(one.parts.map(\.bars) == other.parts.map(\.bars), "\(one.parts.map(\.bars)) · \(other.parts.map(\.bars))")
        #expect(one.parts.map(\.role) == other.parts.map(\.role), "\(one.parts.map(\.role)) · \(other.parts.map(\.role))")
        #expect(one.parts.map(\.chordText) == other.parts.map(\.chordText), "\(one.parts.map(\.chordText)) · \(other.parts.map(\.chordText))")
    }

    @Test func theShortExamplesAreTheSameCommandInBothLanguages() throws {
        // A groove is written into a song with nothing in it yet (over a song it is a new one, for the composer).
        let written = try ProjectTemplates.make(name: "Example", bpm: 120, root: 0, minor: false, bars: 8, template: .starter)
        for (en, ru) in [("Create a house groove; 8 bars; Seed 42", "Создай хаус грув; 8 тактов; Вариант 42"),
                         ("Jazz it up", "Поджазуй"),
                         ("Chorus 8 bars: Am F C G each 2 bars", "Припев 8 тактов: Am F C G по два такта")] {
            let song = en.hasPrefix("Create") ? Project(name: "Example") : written
            let part = try #require(song.sections.first).id
            let way = AssistantRoute.route(en, project: song, selectedSectionID: part)
            #expect(way == AssistantRoute.route(ru, project: song, selectedSectionID: part), "\(en)")
            guard way == .command else { Issue.record("\(en) goes \(way)"); continue }
            let one = try AssistantEngine.propose(en, project: song, sectionID: part), other = try AssistantEngine.propose(ru, project: song, sectionID: part)
            #expect(one.operations.map(\.type) == other.operations.map(\.type), "\(en)")
            #expect(one.operations.map(\.bars) == other.operations.map(\.bars), "\(en)")
        }
    }
}
