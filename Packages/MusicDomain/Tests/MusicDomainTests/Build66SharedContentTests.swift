import Foundation
import Testing
@testable import MusicDomain

/// 66 · G: what other people send (remix links, the room nearby) is filtered, can be blocked by name and reported
/// (App Review Guideline 1.2).
@Suite("66 · Shared content safety")
struct Build66SharedContentTests {
    private func song(name: String = "Rain on glass") throws -> Project {
        let base = try ProjectTemplates.make(name: "New", bpm: QuickTrack.tempo(for: .lofi, seed: 0), root: 2, minor: true,
                                             bars: QuickTrack.sectionBars, template: .empty)
        var project = try QuickTrack.make(from: base, genre: .lofi, seed: 0).project
        project.name = name
        project.license = SongLicense.attribution.rawValue
        return project
    }

    // MARK: Filter

    @Test func strongWordsAreMaskedInEnglishAndRussian() {
        #expect(SharedContentFilter.clean("What the fuck") == "What the f***")
        #expect(SharedContentFilter.clean("Bullshit blues") == "B******* blues")
        #expect(SharedContentFilter.clean("Ты сука") == "Ты с***")
        #expect(SharedContentFilter.clean("Ёбаный припев") == "Ё***** припев")
        #expect(SharedContentFilter.clean("распиздяй") == "р********")
        #expect(SharedContentFilter.clean("sh1t and $hit") == "s*** and $***", "digit and symbol stand-ins")
        #expect(SharedContentFilter.flags("Motherfucker") && !SharedContentFilter.flags("Mother"))
    }

    @Test func ordinaryWordsThatContainTheLettersStay() {
        for text in ["оскорблять", "застрахуйте", "хлебание", "художник", "сучок", "педикюр", "Scunthorpe", "assess", "class",
                     "cocktail", "Dick Dale", "ritardando", "retard here", "Shiite", "Verse", "Припев", "Bridge 2"] {
            #expect(SharedContentFilter.clean(text) == text, "\(text)")
            #expect(!SharedContentFilter.flags(text), "\(text)")
        }
    }

    @Test func invisibleDirectionAndZeroWidthMarksAreRemovedButLineBreaksStay() {
        #expect(SharedContentFilter.clean("An\u{202E}a") == "Ana")
        #expect(SharedContentFilter.clean("A\u{200B}n\u{FEFF}a\u{2066}") == "Ana")
        #expect(SharedContentFilter.clean("line one\nline two\tend") == "line one\nline two\tend")
        #expect(SharedContentFilter.clean("bell\u{07}") == "bell")
        #expect(SharedContentFilter.clean("f\u{200B}uck") == "f***", "a hidden mark does not hide a word")
    }

    @Test func aReceivedRemixHasItsWordsCleanedAndItsMusicUnchanged() throws {
        var original = try song(name: "Fuck this town")
        original.sections[0].name = "Verse \u{202E}shit"
        original.markers = [Marker(tick: barTicks, text: "сука, громче")]
        let url = try RemixLink.link(original, author: "Bitchy\u{200B} Bob")
        let opened = try RemixLink.project(from: try #require(RemixLink.payload(from: url)))
        let shown = SharedContentFilter.received(opened)
        #expect(shown.remixOf?.title == "F*** this town")
        #expect(shown.remixOf?.author == "B***** Bob")
        #expect(shown.name.hasPrefix("F*** this town · "))
        #expect(shown.sections[0].name == "Verse s***")
        #expect(shown.markers?.map(\.text) == ["с***, громче"])
        #expect(shown.remixOf?.license == opened.remixOf?.license)
        func notes(_ project: Project) -> [String] { Compiler.notes(project).map { "\($0.tick) \($0.duration) \($0.pitch) \($0.velocity) \($0.track) \($0.pad)" }.sorted() }
        #expect(notes(shown) == notes(opened), "the music is note for note the same")
        #expect(shown.id == opened.id && shown.bpm == opened.bpm && shown.sections.count == opened.sections.count)
        // A clean song comes through untouched.
        let clean = try RemixLink.project(from: try #require(RemixLink.payload(from: try RemixLink.link(try song(), author: "Ana"))))
        #expect(SharedContentFilter.received(clean) == clean)
    }

    // MARK: Blocking

    @Test func blockingIsByNameIgnoringCaseSpacesAndYo() {
        var blocked = BlockedPeople()
        #expect(blocked.isEmpty && !blocked.contains("Ana") && !blocked.contains(nil))
        let first = blocked.block("  Ana  Petrova ")
        #expect(first && blocked.names == ["Ana Petrova"])
        #expect(blocked.contains("ana petrova") && blocked.contains("ANA\u{200B} PETROVA") && !blocked.contains("Ana"))
        let again = blocked.block("ana petrova")
        #expect(!again, "already blocked")
        let fyodor = blocked.block("Фёдор")
        #expect(fyodor && blocked.contains("Федор") && blocked.names.first == "Фёдор", "newest first")
        let empty = blocked.block("   ")
        #expect(!empty, "an empty name is never blocked")
        #expect(!blocked.contains(""))
        blocked.unblock("ANA PETROVA")
        #expect(blocked.names == ["Фёдор"])
    }

    @Test func theListIsKeptOnThisDeviceAndBounded() throws {
        let suite = "la-grilla-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(BlockedPeople.load(defaults).isEmpty)
        var blocked = BlockedPeople()
        blocked.block("Ana"); blocked.block("Boris")
        blocked.save(defaults)
        #expect(BlockedPeople.load(defaults) == blocked)
        #expect(BlockedPeople.load(defaults, key: "other").isEmpty, "UI tests keep their own list")
        blocked.unblock("Ana"); blocked.unblock("Boris")
        blocked.save(defaults)
        #expect(defaults.data(forKey: BlockedPeople.storageKey) == nil)
        var many = BlockedPeople()
        for index in 0..<(BlockedPeople.limit + 5) { many.block("Name \(index)") }
        #expect(many.names.count == BlockedPeople.limit && many.names.first == "Name \(BlockedPeople.limit + 4)")
        #expect(BlockedPeople(names: ["Ana", "ana", " ", "Boris"]).names == ["Ana", "Boris"])
    }

    // MARK: Reports

    @Test func aReportOpensThePublishedContactWithTheReasonAndNoPrivateMaterial() throws {
        let report = ContentReport(subject: .song(title: "Fuck this town", author: "Bob"), reason: .harassment,
                                   note: String(repeating: "a", count: ContentReport.noteLimit + 40))
        let body = report.body(appVersion: "1.0.0 (66)")
        #expect(body.contains("Reason: Harassment or threats"))
        #expect(body.contains("Song: “F*** this town”") && body.contains("Shared by: Bob"))
        #expect(body.contains("La Grilla 1.0.0 (66)"))
        #expect(!body.contains(String(repeating: "a", count: ContentReport.noteLimit + 1)), "the note is bounded")
        #expect(!body.contains("lagrilla://"), "never the remix link")
        let url = report.url(appVersion: "1.0.0 (66)")
        #expect(url.absoluteString.hasPrefix(ContentReport.newIssue.absoluteString + "?"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "title" }?.value == "Report: shared song (harassment)")
        #expect(items.first { $0.name == "body" }?.value == body)
        #expect(items.first { $0.name == "labels" }?.value == "report")
        let room = ContentReport(subject: .roomParticipant(name: "Bo\u{202E}ris")).body(appVersion: "1")
        #expect(room.contains("Room participant: Boris"))
        let claude = ContentReport(subject: .claudeAnswer(feature: "Lyrics"), reason: .other, note: "  ").body(appVersion: "1")
        #expect(claude.contains("Claude answer in: Lyrics") && !claude.contains("What happened"))
        #expect(ContentReport.Reason.allCases.count == 5)
        let general = ContentReport(subject: .general, reason: .copyright, note: "A song in the examples")
        #expect(general.title == "Report: in the app (copyright)" && general.body(appVersion: "1").contains("What happened: A song in the examples"))
    }

    // MARK: Strings

    /// `Safety.strings` exists in RU and EN with the same keys and placeholders; English values are their keys; every
    /// literal the app reads through `SafetyCopy` and every reason title is in it (the presentation audit cannot see
    /// through the helper).
    @Test func everySafetyStringTheAppReadsIsTranslated() throws {
        let root = SoundRealismCompatibilityTests.repository
        func table(_ language: String) throws -> [String: String] {
            let url = root.appendingPathComponent("Resources/\(language).lproj/Safety.strings")
            let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            return try #require(value as? [String: String], "Safety \(language) parses")
        }
        let en = try table("en"), ru = try table("ru")
        #expect(Set(en.keys) == Set(ru.keys), "the same keys in RU and EN")
        let placeholder = try NSRegularExpression(pattern: "%(?:@|%|lld|d)")
        func formats(_ text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        }
        for (key, value) in en { #expect(value == key, "English values are their keys: \(key)") }
        for (key, value) in ru { #expect(formats(key) == formats(value), "placeholders of \(key)") }
        for reason in ContentReport.Reason.allCases { #expect(en[reason.title] != nil, "\(reason.title) is translated") }
        let pattern = try NSRegularExpression(pattern: #"\bSafetyCopy\.(?:text|key|format)\(\s*"((?:[^"\\]|\\.)*)""#)
        var checked = 0
        for folder in ["App", "App/Tablet", "Features", "AudioRuntime"] {
            let directory = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: directory.path) where file.hasSuffix(".swift") {
                let source = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
                for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    let literal = (source as NSString).substring(with: match.range(at: 1))
                    let key = try JSONDecoder().decode(String.self, from: Data("\"\(literal)\"".utf8))
                    #expect(en[key] != nil, "\(file): “\(key)” is not in Safety.strings")
                    checked += 1
                }
            }
        }
        #expect(checked >= 20)
    }

    // MARK: The room nearby

    @Test func aBlockedNameIsDeclinedWithoutAskingTheHost() throws {
        let harness = RoomHarness(project: .demo())
        let blocked = BlockedPeople(names: ["Boris"])
        harness.host.refuses = { blocked.contains($0) }
        let boris = harness.join("boris")
        #expect(boris.phase == .closed(.denied(.declined, hostName: "Anya")), "as if the host said no")
        #expect(harness.host.requests.isEmpty && harness.host.participants.count == 1)
        #expect(!harness.hostEvents.contains { if case .joinRequest = $0 { true } else { false } }, "no alert for a blocked name")
        // The QR code does not get round it.
        let qr = harness.join("Boris", link: harness.host.makeLink())
        #expect(qr.phase == .closed(.denied(.declined, hostName: "Anya")))
        // Others still come in.
        let vera = harness.join("Vera")
        #expect(harness.host.participants.map(\.name) == ["Anya", "Vera"])
        if case .closed = vera.phase { Issue.record("Vera is let in") }
    }
}
