import Foundation
import Testing
@testable import MusicDomain

/// 66 · AI surfaces and AI compliance (December 2026 guidelines report): the consent facts
/// (App Store 5.1.2(i)), the working statuses, "What changed" and the honest quick commands.
struct Build66AITests {
    static let root = SoundRealismCompatibilityTests.repository

    static func sources(_ folders: [String]) throws -> [(name: String, text: String)] {
        var result: [(name: String, text: String)] = []
        for folder in folders {
            let url = root.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where name.hasSuffix(".swift") {
                result.append((name, try String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)))
            }
        }
        return result
    }

    // MARK: Working statuses (HIG Generative AI: say what is happening, never "Processing…")

    @Test func everyClaudeTaskHasItsOwnWorkingLine() throws {
        let profile = try NSRegularExpression(pattern: #"ClaudeTaskProfile\(id:\s*"([^"]+)""#)
        var ids: Set<String> = []
        for file in try Self.sources(["Packages/MusicDomain/Sources/MusicDomain"]) {
            for match in profile.matches(in: file.text, range: NSRange(file.text.startIndex..., in: file.text)) {
                if let range = Range(match.range(at: 1), in: file.text) { ids.insert(String(file.text[range])) }
            }
        }
        #expect(ids.count >= 20, "The scan finds the Claude tasks (\(ids.count))")
        let missing = ids.filter { ClaudeProgress.lines[$0] == nil }.sorted()
        #expect(missing.isEmpty, "Tasks without a working line: \(missing)")
        for (id, line) in ClaudeProgress.lines {
            #expect(line.hasPrefix("Claude "), "\(id): Claude by name")
            #expect(!line.localizedCaseInsensitiveContains("processing"), "\(id): \(line)")
        }
    }

    @Test func theWorkingLineFollowsTheRequest() {
        #expect(ClaudeProgress.status(task: nil, elapsed: 30) == ClaudeProgress.onDeviceLine, "On this iPhone, said so")
        #expect(ClaudeProgress.status(task: "bar-edit", elapsed: 0) == ClaudeProgress.sendingLine, "First on its way to Anthropic")
        #expect(ClaudeProgress.status(task: "bar-edit", elapsed: 5) == "Claude is rewriting the chosen bars…")
        #expect(ClaudeProgress.status(task: "bar-edit", elapsed: ClaudeProgress.slow + 1) == ClaudeProgress.slowLine, "A long answer is normal, Stop stays")
        #expect(ClaudeProgress.status(task: "a-new-task", elapsed: 5) == ClaudeProgress.fallbackLine)
        #expect(ClaudeProgress.slowLine.contains("Stop"))
    }

    // MARK: Consent facts (App Store 5.1.2(i), 5.1.1(ii))

    @Test func theConsentSaysWhatGoesWhereAndForHowLong() {
        let music = ClaudeDisclosure.sent(.music)
        #expect(music.first == ClaudeDisclosure.typed, "The typed words are named first")
        #expect(Array(music.dropFirst()) == ClaudeDataScope.music.titles)
        #expect(ClaudeDisclosure.sent([.music, .notes]).count == 3)
        // Never sent: audio always; the lyrics unless the feature reads them.
        #expect(ClaudeDisclosure.neverSent(.music).contains("audio"))
        #expect(ClaudeDisclosure.neverSent(.music).contains("your lyrics"))
        #expect(!ClaudeDisclosure.neverSent([.music, .lyrics]).contains("lyrics"), "A feature that reads the lyrics never says they stay")
        #expect(ClaudeDisclosure.neverSent([.music, .lyrics]).contains("audio"))
        // Where it goes and how long it stays.
        #expect(ClaudeDisclosure.destination(throughServer: true).contains("La Grilla server"))
        #expect(ClaudeDisclosure.destination(throughServer: false).contains("your own key"))
        for server in [true, false] {
            let retention = ClaudeDisclosure.retention(throughServer: server)
            #expect(retention.contains("30 days"))
            #expect(retention.contains("does not train"))
        }
        #expect(ClaudeDisclosure.retention(throughServer: true).contains("does not store"))
        // Withdrawable, the app stays useful, nothing paid depends on it (5.1.1(ii), (iv)).
        #expect(ClaudeDisclosure.withdraw.contains("Settings › Claude"))
        #expect(ClaudeDisclosure.withdraw.contains("on this iPhone"))
        #expect(ClaudeDisclosure.withdraw.contains("nothing you pay for"))
        // The two choices, as the report words them.
        #expect(ClaudeDisclosure.send == "Send to Claude")
        #expect(ClaudeDisclosure.notNowOnDevice == "Not now — on this iPhone")
        #expect(ClaudeDisclosure.mark == "Claude · Anthropic")
        // Every kind of data can be taken back alone in Settings.
        #expect(ClaudeDisclosure.kinds.reduce(ClaudeDataScope()) { $0.union($1) } == .all)
        #expect(ClaudeDisclosure.privacyPolicy(russian: true).absoluteString.hasSuffix("docs/privacy/ru.md"))
        #expect(ClaudeDisclosure.privacyPolicy(russian: false).absoluteString.hasSuffix("docs/privacy/en.md"))
        #expect(ClaudeDisclosure.anthropicPrivacy.host == "www.anthropic.com")
    }

    /// The privacy policy says the same as the sheet: 30 days, no training, the two choices and the
    /// marks, in both languages.
    @Test func thePrivacyPolicyMatchesTheSheet() throws {
        let en = try String(contentsOf: Self.root.appendingPathComponent("docs/privacy/en.md"), encoding: .utf8)
        let ru = try String(contentsOf: Self.root.appendingPathComponent("docs/privacy/ru.md"), encoding: .utf8)
        #expect(en.contains("30 days"))
        #expect(en.contains("not used to train"))
        #expect(ru.contains("30 дней"))
        #expect(ru.contains("не используются для обучения"))
        for (policy, choices) in [(en, ["Send to Claude", "Not now — on this iPhone", "On this iPhone"]),
                                  (ru, ["Отправить в Claude", "Не сейчас — на этом iPhone", "На этом iPhone"])] {
            #expect(policy.contains(ClaudeDisclosure.mark))
            for choice in choices { #expect(policy.contains(choice), "\(choice)") }
        }
    }

    /// Guideline 2.2: the shipping words for the built-in connection never read as a test or beta
    /// build ("Test access is on", "Claude is on for this test" are gone), in both languages.
    @Test func theBuiltInConnectionIsNotCalledATest() throws {
        for language in ["en", "ru"] {
            for table in ["Localizable", "AI"] {
                let url = Self.root.appendingPathComponent("Resources/\(language).lproj/\(table).strings")
                let strings = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
                for (key, value) in strings where key.localizedCaseInsensitiveContains("claude") || value.localizedCaseInsensitiveContains("claude") {
                    for word in ["test access", "for this test", "тестовый доступ", "для теста"] {
                        #expect(!value.localizedCaseInsensitiveContains(word), "\(language) \(table): \(key)")
                    }
                }
            }
        }
        let app = try String(contentsOf: Self.root.appendingPathComponent("Resources/ru.lproj/AI.strings"), encoding: .utf8)
        #expect(app.contains("\"Claude connected · built-in access\" = \"Claude подключён · встроенный доступ\";"))
    }

    // MARK: The AI table

    /// Every key read with `AIStrings.t` (the literals of its first argument, ternaries included)
    /// and every constant of the sheet and the statuses is in AI.strings, RU and EN.
    @Test func everyAIKeyIsTranslated() throws {
        func table(_ language: String) throws -> [String: String] {
            let url = Self.root.appendingPathComponent("Resources/\(language).lproj/AI.strings")
            return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
        }
        let en = try table("en"), ru = try table("ru")
        var keys: Set<String> = []
        for file in try Self.sources(["App", "Features", "AudioRuntime", "Packages/MusicDomain/Sources/MusicDomain"]) where file.text.contains("AIStrings.t(") {
            keys.formUnion(Self.firstArgumentLiterals(of: "AIStrings.t(", in: file.text))
        }
        #expect(keys.count >= 20, "The scan finds the AI keys (\(keys.count))")
        let constants = [ClaudeDisclosure.markSpoken, ClaudeDisclosure.onDevice, ClaudeDisclosure.onDeviceSpoken, ClaudeDisclosure.send,
                         ClaudeDisclosure.notNowOnDevice, ClaudeDisclosure.notNow, ClaudeDisclosure.title, ClaudeDisclosure.lead,
                         ClaudeDisclosure.typed, ClaudeDisclosure.withdraw, ClaudeDisclosure.policies, ClaudeDisclosure.ourPolicy,
                         ClaudeDisclosure.anthropicPolicy, ClaudeDisclosure.neverSent(.music), ClaudeDisclosure.neverSent(.lyrics),
                         ClaudeDisclosure.destination(throughServer: true), ClaudeDisclosure.destination(throughServer: false),
                         ClaudeDisclosure.retention(throughServer: true), ClaudeDisclosure.retention(throughServer: false),
                         ClaudeProgress.sendingLine, ClaudeProgress.slowLine, ClaudeProgress.fallbackLine, ClaudeProgress.onDeviceLine]
            + Array(ClaudeProgress.lines.values)
        keys.formUnion(constants)
        let missing = keys.filter { en[$0] == nil || ru[$0] == nil }.sorted()
        #expect(missing.isEmpty, "Missing in AI.strings: \(missing)")
        let untranslated = ru.filter { $0.key == $0.value }.map(\.key).sorted()
        #expect(untranslated.isEmpty, "Russian equals English: \(untranslated)")
        #expect(ru["Send to Claude"] == "Отправить в Claude")
        #expect(ru["Not now — on this iPhone"] == "Не сейчас — на этом iPhone")
        #expect(ru["On this iPhone"] == "На этом iPhone")
    }

    /// The string literals of a call's first argument (before its first top-level comma).
    static func firstArgumentLiterals(of call: String, in source: String) -> [String] {
        var keys: [String] = []
        var rest = Substring(source)
        while let found = rest.range(of: call) {
            var index = found.upperBound, depth = 1, quoted = false, escaped = false, firstArgument = true
            var current = ""
            while index < rest.endIndex, depth > 0 {
                let char = rest[index]
                if quoted {
                    if escaped { escaped = false; current.append(char) }
                    else if char == "\\" { escaped = true; current.append(char) }
                    else if char == "\"" {
                        quoted = false
                        if firstArgument, let decoded = try? JSONSerialization.jsonObject(with: Data(("\"" + current + "\"").utf8), options: .fragmentsAllowed) as? String {
                            keys.append(decoded)
                        }
                    } else { current.append(char) }
                } else if char == "\"" { quoted = true; current = "" }
                else if "([{".contains(char) { depth += 1 }
                else if ")]}".contains(char) { depth -= 1 }
                else if char == ",", depth == 1 { firstArgument = false }
                index = rest.index(after: index)
            }
            rest = rest[index...]
        }
        return keys
    }

    // MARK: What changed (#47: the diff before Apply, the summary after)

    static func song() throws -> (project: Project, chorus: MusicDomain.Section) {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let chorus = try #require(project.sections.last)
        let chords = [Chord(root: 5), Chord(root: 7), Chord(root: 0), Chord(root: 9, quality: .minor)].map { BackingEditor.ChordSlot($0, beats: 4) }
        try BackingEditor.writeChords(chords, sectionID: chorus.id, fill: true, in: &project)
        return (project, chorus)
    }

    @Test func whatChangedNamesTheBarsAndTheChords() throws {
        let (before, chorus) = try Self.song()
        var after = before
        // The last two bars of the song change (nothing after them for a voicing to lead into).
        let chords = [Chord(root: 5), Chord(root: 7), Chord(root: 2, quality: .minor), Chord(root: 4, quality: .minor)]
            .map { BackingEditor.ChordSlot($0, beats: 4) }
        try BackingEditor.writeChords(chords, sectionID: chorus.id, fill: true, in: &after)
        let first = chorus.start / barTicks
        let summary = AIChangeSummary(before: before, after: after)
        #expect(summary.changedBars.map(\.index) == [first + 2, first + 3], "Only the two rewritten bars: \(summary.changedBars.map(\.index))")
        let third = try #require(summary.changedBars.first)
        #expect(third.before == ["C"] && third.after == ["Dm"], "\(third.before) → \(third.after)")
        #expect(third.chordsChanged && third.parts.contains(.harmony))
        #expect(third.section == "Chorus")
        #expect(!summary.bars[first].changed, "An untouched bar stays unlit")
        let line = try #require(summary.lines.first)
        #expect(line.hasPrefix("Bars \(first + 3)–\(first + 4): C → Dm, Am → Em"), "\(line)")
        #expect(!summary.isEmpty)
        #expect(summary.applied.hasPrefix("What changed: Bars \(first + 3)–\(first + 4)"), "\(summary.applied)")
        #expect(summary.applied.hasSuffix("One Undo brings it back."))
        // The strip shows the scope only.
        let scoped = AIChangeSummary(before: before, after: after, scope: (first + 2)...(first + 2))
        #expect(scoped.bars.map(\.index) == [first + 2])
        #expect(scoped.displayBars().count == 1)
    }

    @Test func nothingChangedSaysSo() throws {
        let (song, _) = try Self.song()
        let same = AIChangeSummary(before: song, after: song)
        #expect(same.isEmpty && same.changedBars.isEmpty)
        #expect(same.headline == "Nothing you can hear changes")
        #expect(same.applied == "Applied. One Undo brings it back.")
    }

    @Test func tempoAndKeyAreNamed() throws {
        let (before, _) = try Self.song()
        var faster = before
        faster.bpm = before.bpm == 100 ? 96 : 100
        let tempo = AIChangeSummary(before: before, after: faster)
        #expect(tempo.lines == ["Tempo \(Int(before.bpm)) → \(Int(faster.bpm)) BPM"], "\(tempo.lines)")
        #expect(tempo.changedBars.isEmpty, "A tempo is not a bar change")
        var moved = before
        moved.keyRoot = (before.keyRoot + 2) % 12
        let key = AIChangeSummary(before: before, after: moved)
        #expect(key.lines.contains("Key \(before.keyName) → \(moved.keyName)"), "\(key.lines)")
    }

    // MARK: Quick commands (#47: only what the planner on this iPhone does)

    @Test func quickCommandsOfferOnlyWhatThisIPhoneDoes() throws {
        let song = try AssistantRouteTests.song(), verse = song.sections[0].id
        for russian in [false, true] {
            let offered = AssistantQuickCommands.examples(russian: russian, project: song, selectedSectionID: verse)
            #expect(!offered.isEmpty, "Some commands are always offered (\(russian ? "ru" : "en"))")
            for text in offered {
                let route = AssistantRoute.route(text, project: song, selectedSectionID: verse)
                #expect(route != .composer, "“\(text)” would need the Claude composer")
                #expect(AssistantQuickCommands.worksOnThisIPhone(text, project: song, selectedSectionID: verse))
            }
            #expect(offered.allSatisfy { QuerySuggestions.assistantExamples(russian: russian).contains($0) }, "Taken from the examples, in their order")
        }
        #expect(AssistantQuickCommands.examples(russian: false, project: song, selectedSectionID: verse).contains("tempo 92"))
        #expect(AssistantQuickCommands.examples(russian: false, project: song, selectedSectionID: verse).contains("transpose up 2"))
        #expect(!AssistantQuickCommands.worksOnThisIPhone("Write a song about the sea", project: song, selectedSectionID: verse),
                "A new song needs Claude: never offered as a quick command")
    }
}
