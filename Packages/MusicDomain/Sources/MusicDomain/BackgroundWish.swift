import Foundation

// MARK: - 84 · A background the words ask for, or refuse
//
// A held string layer nobody had asked for lay under GoGo Penguin, a solo handpan and two desert guitars («лишний фоновый
// синтезатор не в тему»). Such a layer now plays only in the styles that live on one (ballads, film music, ambient, pop, bossa
// nova…) and where the words ask for it; what they refuse is left out of every style, and a layer the app adds by itself is
// named in the notes.

/// What the words say about a held background: "with a soft pad", «тихий фон из струнных», "no strings", «без фона».
/// The song itself is often called one («спокойный фон под хэндпан», "background music"): that asks for no extra layer.
public struct BackgroundWish: Equatable, Hashable, Sendable {
    /// The words ask for a background.
    public var asked = false
    /// The background they name: strings, an organ or a synth pad; nil leaves it to the style.
    public var named: TextureSpec.Bed?
    /// The backgrounds they leave out.
    public var refused: Set<TextureSpec.Bed> = []
    /// The instrument the words call a background ("a string pad", «фон из струнных», "strings in the background"): it holds the
    /// chords quietly, so it takes neither the chord track nor the lead (`InstrumentRequest.instruments(in:)`).
    public var held: String?

    public init() {}

    public init(_ text: String) {
        let list = Self.words(text)
        guard !list.isEmpty else { return }
        let readings = InstrumentRequest.readings(list)
        for reading in readings where !reading.negated {
            guard let bed: TextureSpec.Bed = reading.entry.id == "strings-ensemble" ? .strings : reading.entry.id == "organ-drawbar" ? .organ : nil else { continue }
            if held == nil, Self.isHeld(reading, in: list) { held = reading.entry.id; asked = true; named = bed }
            // Strings by name play the chords or the lead when a track is free for them, the background when none is.
            else if bed == .strings, named == nil { asked = true; named = .strings }
        }
        for index in list.indices {
            if Self.isPad(list, at: index) {
                // "No pads", "no synth pads": nothing held under the song, no strings in the pad's place either (strings by name play).
                guard !InstrumentRequest.negated(list, at: index) else { refused = Self.all.filter { $0 == .pad || $0 != named }; continue }
                asked = true
                named = named ?? .pad
            } else if Self.isBackground(list, at: index) {
                if InstrumentRequest.negated(list, at: index) { refused = Self.all } else if Self.asks(list, at: index) { asked = true }
            }
        }
        // 84: "organ instead of strings" leaves the strings out of the background too.
        let replaced = MusicStyleProfile.substitutions(list, readings: readings).map(\.replaced)
        if named == .strings, replaced.contains("strings-ensemble") { named = nil; asked = false }
        for entry in readings.filter({ $0.negated && !$0.own || replaced.contains($0.entry.id) }).map(\.entry) {
            if entry.family == .strings { refused.insert(.strings) }
            if entry.id.hasPrefix("organ") { refused.insert(.organ) }
        }
        if InstrumentRequest.synthRefusal(text).contains(.pad) { refused.insert(.pad) }
        // "Only piano and violin": nothing but what the words name.
        if !asked, InstrumentRequest.namesOnly(text) { refused = Self.all }
        if named == .pad, refused.contains(.pad), !refused.contains(.strings) { named = .strings }
    }

    static let all: Set<TextureSpec.Bed> = [.strings, .organ, .pad]

    /// The request's words, "synth-pad" and «синт-пэд» as two.
    static func words(_ text: String) -> [String] {
        InstrumentRequest.words(text).flatMap { word -> [String] in
            let parts = word.split(separator: "-").map(String.init)
            return parts.count > 1 && parts.contains(where: { pads.contains($0) || $0 == "background" || $0.hasPrefix("фонов") }) ? parts : [word]
        }
    }

    static let pads: Set<String> = ["pad", "pads", "пэд", "пэды", "пэда", "пэду", "пэдом", "пэде", "пэдов", "пэдами", "пэдах", "пад", "пады", "падом", "падов", "падами"]

    /// A held pad, not a drum pad.
    static func isPad(_ words: [String], at index: Int) -> Bool {
        guard pads.contains(words[index]) else { return false }
        let before = index > 0 ? words[index - 1] : "", after = index + 1 < words.count ? words[index + 1] : ""
        return !["drum", "drums", "beat", "launch", "finger", "mpc", "драм", "ударные", "ударных", "барабанные"].contains(before) && !InstrumentRequest.isBeatWord(after)
    }

    /// Whether the words call this instrument a background: "string pad", «фоновые струнные», «фон из струнных», "strings in the background".
    private static func isHeld(_ reading: InstrumentRequest.Reading, in words: [String]) -> Bool {
        let end = reading.index + reading.length
        func word(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        func names(_ index: Int) -> Bool { pads.contains(word(index)) || nouns.contains(word(index)) || word(index).hasPrefix("фонов") }
        if pads.contains(word(end)) || word(end) == "фоном" || word(reading.index - 1) == "background" || word(reading.index - 1).hasPrefix("фонов") { return true }
        if ["in", "на", "в"].contains(word(end)), nouns.contains(word(end + 1)) || (word(end + 1) == "the" && nouns.contains(word(end + 2))) { return true }
        // «Фон из тихих струнных», "a pad of soft strings".
        return (2...3).contains { back in ["из", "of"].contains(word(reading.index - back + 1)) && names(reading.index - back) }
    }

    /// The noun of a background layer after "background" or «фоновый».
    private static let layers = ["layer", "string", "texture", "drone", "atmosphere", "ambience", "wash", "organ", "synth", "слой", "слоя", "слою", "слоем", "слои",
                                 "струнн", "текстур", "атмосфер", "подклад", "синт", "орган", "гул"]
    private static let nouns: Set<String> = ["background", "фон", "фона", "фону", "фоном", "фоне"]
    /// Words that add something to the song before them.
    private static let adds: Set<String> = ["with", "plus", "and", "add", "adding", "over", "&", "с", "со", "и", "плюс", "добавь", "добавить", "добавьте", "нужен"]
    /// Words that say what the whole song is a background for («фон под хэндпан», "background for a story").
    private static let purposes: Set<String> = ["for", "to", "под", "для", "к", "ко"]

    /// The word names a held background ("background", «фон», «фоновый слой»), not background music, vocals or noise.
    private static func isBackground(_ words: [String], at index: Int) -> Bool {
        let word = words[index], after = index + 1 < words.count ? words[index + 1] : ""
        let layer = pads.contains(after) || layers.contains { after.hasPrefix($0) }
        if word.hasPrefix("фонов") { return layer }
        guard nouns.contains(word) else { return false }
        // "Background" before another noun describes that noun ("background music").
        return layer || after.isEmpty || word != "background" || InstrumentRequest.isPunctuation(after)
            || InstrumentRequest.breaks.contains(after) || purposes.contains(after) || ["of", "behind", "under", "in", "from", "throughout", "or", "nor"].contains(after)
    }

    /// Whether the background at `index` is a layer of the song («…, тихий фон», "with a soft background", «фоновый слой»,
    /// «фон из струнных») rather than what the song is.
    private static func asks(_ words: [String], at index: Int) -> Bool {
        let after = index + 1 < words.count ? words[index + 1] : ""
        if pads.contains(after) || layers.contains(where: { after.hasPrefix($0) }) || after == "из" { return true }
        var back = index - 1
        while back >= 0, index - back <= 4 {
            let word = words[back]
            // "Piano in the background", «на фоне»: where something plays, not a layer of its own.
            if ["in", "в", "на"].contains(word) { return false }
            if adds.contains(word) { return !purposes.contains(after) || ["with", "с", "со"].contains(word) }
            // "Acoustic guitar, soft background": a phrase of its own after what plays.
            if InstrumentRequest.isPunctuation(word) { return after.isEmpty || InstrumentRequest.isPunctuation(after) || InstrumentRequest.breaks.contains(after) }
            back -= 1
        }
        return false
    }
}
