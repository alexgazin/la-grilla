import Foundation

// MARK: - 84 · A key named in words

/// A key the words of a request name: "in D minor", «в до миноре», "B flat major", «фа-диез минор», "the key of Am", "a waltz in G".
///
/// The letter A needs care. "A minor song", "in a minor key" and "a major drop after the break" name a mode and no note; "in a minor" and "house, a minor,
/// 124 BPM" name the note. A small "a", or one that opens a sentence, is the article when a noun follows in the same phrase.
struct NamedKey: Hashable, Sendable {
    var root: Int, minor: Bool

    /// The first key the words name, read with the letters as they were typed.
    static func first(in text: String) -> NamedKey? { all(in: text).first }

    /// Every key the words name, in their order.
    static func all(in text: String) -> [NamedKey] {
        let source = text as NSString
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String {
            match.range(at: index).location == NSNotFound ? "" : source.substring(with: match.range(at: index))
        }
        var found: [(place: Int, key: NamedKey)] = []
        for match in SongFormBrief.matches(spelled, text) {
            let note = group(match, 1)
            if note.lowercased() == "a", isArticle(at: match.range.location, before: NSMaxRange(match.range), in: source) { continue }
            guard let root = pitch(note, sign: group(match, 2)) else { continue }
            found.append((match.range.location, NamedKey(root: root, minor: ["minor", "минор"].contains(group(match, 3).lowercased()))))
        }
        for match in SongFormBrief.matches(short, text) {
            guard let root = pitch(group(match, 1), sign: group(match, 2)) else { continue }
            let mode = group(match, 3)
            found.append((match.range.location, NamedKey(root: root, minor: ["m", "min"].contains(mode) || (mode.isEmpty && ChordKeyFinder.mode(in: text) == true))))
        }
        return found.sorted { $0.place < $1.place }.map(\.key)
    }

    /// What makes "minor" or "major" the name of a chord and no key: "D minor seven", "major sevenths", «минорные септаккорды». "In D minor 6/8" and
    /// "in minor, chords: Am F" stay keys.
    static let noChordKind = #"(?![ \t-]*(?:(?:6|7|9|11|13)(?![\d/]|[ \t-]*(?:bars?|measures?|bpm|min|sec|parts?|sections?|times|такт|бпм|мин|сек|част|раз))|(?:third|sixth)s?\b(?![ \t]+(?:part|section|verse|chorus))"#
        + #"|seven(?:ths?)?\b|nin(?:e|ths?)\b|triads?|терци|секст|септ|нон[аы]|трезвуч|(?:chords?\b|аккорд[а-яё]*(?![а-яё]))(?![ \t]*[:=]|[ \t]+(?-i:[A-G]))))"#
    private static let sharpOrFlat = #"(?:[\s-]*(sharp|flat|диез|бемоль))?"#
    private static let spelled = #"(?<![\p{L}\d♯#♭])([a-h](?:[#♯b♭])?|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"[\s-]*(?:(?:natural|harmonic|melodic|натуральн[а-яё]*|гармоническ[а-яё]*|мелодическ[а-яё]*)\s+)?(minor|major|минор|мажор)(?:е|а|у|ом|ный|ная|ное|ную|ной|ном)?(?![\p{L}\d])"# + noChordKind
    /// "in Am", "key: F#m", "a waltz in G", «блюз в ля»: a capital letter, and the phrase ends there.
    private static let short = #"(?<![\p{L}\d])(?:in|key(?:\s+of)?|в|тональност[ьи])(?:\s*[:=]\s*|\s+)((?-i:[A-H](?:[#♯b♭])?)|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"(?-i:(m|min|maj))?(?=\s*(?:$|[.,;:!?()\n–—])|\s+(?:\d|(?:with|at|for|and|by|about|please|с|со|на|для|и|про|пожалуйста)(?![\p{L}\d])(?!\s+(?-i:[A-H])(?!\p{L}))))"#

    private static func pitch(_ note: String, sign: String) -> Int? {
        let names = ["до": 0, "ре": 2, "ми": 4, "фа": 5, "соль": 7, "ля": 9, "си": 11, "c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11, "h": 11]
        let note = note.lowercased(), signs = ["sharp": 1, "диез": 1, "flat": -1, "бемоль": -1]
        guard let root = names[note] ?? names[String(note.prefix(1))] else { return nil }
        let written = names[note] != nil ? 0 : ["#", "♯"].contains(note.dropFirst()) ? 1 : -1
        return (root + written + (signs[sign.lowercased()] ?? 0) + 12) % 12
    }

    private static func isArticle(at start: Int, before end: Int, in text: NSString) -> Bool {
        let head = text.substring(to: start).trimmingCharacters(in: .whitespaces)
        if text.substring(with: NSRange(location: start, length: 1)) == "A", let last = head.last, !".!?\n«\"".contains(last) { return false }
        let phrase = text.substring(from: end).prefix { character in !",.;:!?()\n–—".contains(character) }.lowercased()
        let words = phrase.split(whereSeparator: { character in !(character.isLetter || character.isNumber) }).map(String.init)
            .prefix { word in !joints.contains(word) && word.first?.isNumber != true }
        return words.prefix(4).contains { word in nouns.contains(word) || nouns.contains(String(word.dropLast(word.hasSuffix("s") ? 1 : 0))) }
    }
    private static let joints: Set<String> = ["with", "at", "for", "and", "but", "or", "in", "on", "to", "over", "by", "from", "about", "using", "without", "like", "please", "is", "of"]
    private static let nouns: Set<String> = ["key", "mode", "mood", "feel", "feeling", "tone", "tonality", "scale", "way", "vibe", "sound", "character", "color", "colour", "flavor", "flavour", "song", "tune", "track", "piece", "number",
        "beat", "groove", "drop", "chorus", "verse", "bridge", "intro", "outro", "section", "part", "progression", "sequence", "interval", "pentatonic", "melody", "theme", "hook", "line", "riff", "pad", "loop", "ballad", "blues", "waltz",
        "lullaby", "anthem", "jam", "backing", "instrumental", "composition", "arrangement", "harmony", "lift", "change", "turn", "twist", "touch", "ending", "finale", "climax", "break", "build", "style"]
}

// MARK: - 84 · The key of a new song by rules

extension RulesBackingComposer {
    /// The song in the key its new form is written in, when that key is free. The words name it ("handpan backing in D minor"), or write chords that spell
    /// it, or name only its mode ("a minor song"); else the style's usual mode. Without a note the song goes to the relative key, as before.
    /// `named`: the key is the musician's own, and the last songs' keys do not move it.
    static func keyed(_ project: Project, words: String, usualMinor: Bool?) -> (project: Project, named: Bool) {
        var keyed = project
        let mode = ChordKeyFinder.mode(in: words)
        if let key = NamedKey.first(in: words) ?? writtenKey(words, mode: mode) {
            keyed.keyRoot = key.root; keyed.minor = key.minor
            return (keyed, true)
        }
        if let minor = mode ?? usualMinor, minor != project.minor {
            keyed.keyRoot = (project.keyRoot + (minor ? 9 : 3)) % 12
            keyed.minor = minor
        }
        return (keyed, false)
    }

    /// The key of the chords the words write out ("chords: Dm Bb F C").
    private static func writtenKey(_ words: String, mode: Bool?) -> NamedKey? {
        let lines = WrittenChords.lines(words, root: 0, minor: mode ?? false), chords = lines.flatMap { $0.steps.map(\.chord) }
        // Degrees ("I V vi IV") name a mode and no note.
        guard chords.count > 1, lines[0].minor == nil else { return nil }
        return ChordKeyFinder.key(of: chords, mode: mode).map { NamedKey(root: $0.root, minor: $0.minor) }
    }
}
