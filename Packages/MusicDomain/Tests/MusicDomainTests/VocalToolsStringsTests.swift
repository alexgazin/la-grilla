import Testing
import Foundation
@testable import MusicDomain

/// 60 · Group H's strings: every key the vocal tools read (`VocalText` in the app) is in
/// `VocalTools.strings` (group H) or `Vocal.strings` (group A), in RU and EN, with the same
/// placeholders; the plural table parses. `Localizable.strings` gets nothing new.
struct VocalToolsStringsTests {
    static let root = SoundRealismCompatibilityTests.repository
    static let files = ["Features/VocalGraph.swift", "Features/PitchGraphView.swift", "Features/HarmonyView.swift", "Features/LyricsTeleprompter.swift"]

    static func table(_ name: String, _ language: String) throws -> [String: String] {
        let url = root.appendingPathComponent("Resources/\(language).lproj/\(name).strings")
        return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String], "\(name) \(language)")
    }

    @Test func everyKeyTheToolsReadIsTranslated() throws {
        let pattern = try NSRegularExpression(pattern: #"VocalText\.(?:t|f|key|keyed)\("((?:[^"\\]|\\.)*)""#)
        var keys = Set<String>()
        for file in Self.files {
            let source = try String(contentsOf: Self.root.appendingPathComponent(file), encoding: .utf8)
            for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                guard let range = Range(match.range(at: 1), in: source) else { continue }
                keys.insert(String(source[range]).replacingOccurrences(of: "\\\"", with: "\""))
            }
        }
        // Keys passed through a variable.
        keys.formUnion(["%@ c", "%@ ms", "As sung", "Right on the note", "Natural", "Robot", "On", "Off", "open", "closed",
                        "Third above", "Fifth", "Octave", "Your own line", "the chord tone above your note", "the chord's fifth, above",
                        "an octave below, fuller", "draw the notes yourself"])
        keys.formUnion(HarmonyInterval.allCases.map(HarmonyLineRowKeys.key))
        #expect(keys.count > 80)
        for language in ["en", "ru"] {
            let own = try Self.table("VocalTools", language), vocal = try Self.table("Vocal", language)
            let missing = keys.filter { own[$0] == nil && vocal[$0] == nil }.sorted()
            #expect(missing.isEmpty, "\(language): \(missing)")
        }
    }

    @Test func theTableMatchesInBothLanguagesAndThePluralsParse() throws {
        let en = try Self.table("VocalTools", "en"), ru = try Self.table("VocalTools", "ru")
        #expect(!en.isEmpty && Set(en.keys) == Set(ru.keys))
        for (key, value) in ru {
            let count = { (text: String) in text.components(separatedBy: "%@").count }
            #expect(count(key) == count(value) && count(key) == count(en[key] ?? ""), "placeholders of \(key)")
        }
        for language in ["en", "ru"] {
            let url = Self.root.appendingPathComponent("Resources/\(language).lproj/VocalTools.stringsdict")
            let plural = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
            #expect(plural["vt.harmony.notes"] != nil && plural["vt.unsure.notes"] != nil)
        }
        // Localizable.strings stays frozen: none of the tools' keys went there.
        let localizable = try Self.table("Localizable", "en")
        #expect(!localizable.keys.contains("Rebuild from the voice") && !localizable.keys.contains("Lay the part's words"))
    }
}

/// The interval names of the harmony rows (`HarmonyLineRow.intervalKey` in the app).
enum HarmonyLineRowKeys {
    static func key(_ interval: HarmonyInterval) -> String {
        switch interval {
        case .thirdAbove: "third above"
        case .thirdBelow: "third below"
        case .fifthAbove: "fifth above"
        case .fifthBelow: "fifth below"
        case .sixthAbove: "sixth above"
        case .octaveAbove: "an octave above"
        case .octaveBelow: "an octave below"
        case .custom: "your own line"
        }
    }
}
