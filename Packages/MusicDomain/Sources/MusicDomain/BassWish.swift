import Foundation

/// 84 · What words that refuse something about the bass leave out: the bass itself ("no bass"), one sound of it ("no muddy bass", «без
/// перегруженного баса», "no distortion on the bass"), its solo, or another instrument with "bass" in its name ("no bass drum").
extension InstrumentRequest {
    /// Sounds of a bass, besides the harsh ones of `bassQualifiers`.
    private static let soundsOfBass: Set<String> = [
        "loud", "heavy", "muddy", "boomy", "booming", "dirty", "gritty", "growling", "growly", "wobble", "wobbly", "busy", "harsh", "aggressive",
        "crunchy", "humming", "fretless", "fat", "big", "deep",
    ]
    /// What makes a sound harsh, by the start of the word.
    private static let harshness = ["distort", "overdriv", "fuzz", "rattl", "buzz", "перегру", "дисторш", "овердрайв", "искаж", "фузз", "дребез", "гудени", "рычани", "хрип"]
    /// Russian words that end like an adjective and name no sound: «без всякого баса», «без лишнего баса» leave the bass out.
    private static let noSound = ["всяк", "люб", "никак", "какого", "каких", "этого", "этих", "самого", "самой", "одного", "одной", "друг", "лишн", "отдельн",
                                  "своего", "своей", "твоего", "вашего", "нашего"]
    private static let between: Set<String> = ["on", "in", "of", "for", "the", "на", "в", "у", "для"]

    /// The word at `place` says which sound of the bass at `index` is meant: «без громкого баса», «без перегруженной бас-гитары».
    static func describesBass(_ words: [String], at place: Int, bass index: Int) -> Bool {
        let word = words[place], feminine = words[index].hasPrefix("бас-гитар") || words[index] == "басовой"
        if soundsOfBass.contains(word) || harshness.contains(where: { word.hasPrefix($0) }) { return true }
        guard word.count > 4, (["ого", "его", "ых", "их"] + (feminine ? ["ой", "ей"] : [])).contains(where: { word.hasSuffix($0) }) else { return false }
        return !noSound.contains { word.hasPrefix($0) }
    }

    /// "No distortion on the bass", «без перегруза на басу»: a clean bass plays.
    static func refusesBassDrive(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            harshness.contains { list[index].hasPrefix($0) } && list[(index + 1)...].prefix(3).drop { between.contains($0) }.first.map(isBassWord) ?? false && negated(list, at: index)
        }
    }

    /// The refused bass word at `index` leaves the bass where it is: a solo («без соло на басу»), a drum or a drop, or the bass guitar where the
    /// words ask for a double bass or the style plays one.
    static func keepsBass(_ words: [String], at index: Int, in text: String) -> Bool {
        func isSolo(_ word: String) -> Bool { word.hasPrefix("solo") || word.hasPrefix("соло") }
        let word = words[index], next = index + 1 < words.count ? words[index + 1] : ""
        let before = words[..<index].suffix(3).reversed().drop { ["on", "the", "of", "на"].contains($0) }.first ?? ""
        if isSolo(next) || isSolo(before) || isBeatWord(next) || next.hasPrefix("drop") || word.hasPrefix("бас-боч") || word.hasPrefix("бас-бараб") { return true }
        guard next.hasPrefix("guitar") || next.hasPrefix("гитар") || word.hasPrefix("бас-гитар") else { return false }
        return readings(words).contains { !$0.negated && doubleBasses.contains($0.entry.id) }
            || (StyleBand.band(for: text)?.bass ?? []).contains { if case .instrument(let id) = $0 { doubleBasses.contains(id) } else { false } }
    }
}
