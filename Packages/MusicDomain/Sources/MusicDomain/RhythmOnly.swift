import Foundation

// MARK: - 84 · "Only bass and drums"

/// 84 · «Чистый грув: только бас и барабаны», "drums only", "no chords": the request still got keys and strings, because only instruments of
/// the catalog could follow "only". The chords are written all the same, so the bass knows where to go and one tap in the mixer brings them
/// back, but they are muted.
public struct RhythmOnly: Equatable, Sendable {
    /// The words limit the song to the bass, the drums or both.
    public private(set) var only = false
    /// The roles that stay silent.
    public private(set) var muted: Set<TrackRole> = []

    private static let chords = ["chord", "harmony", "harmonies", "аккорд", "гармония", "гармонии", "гармонию", "гармонией", "созвуч"]
    private static let nothing: [[String]] = [["nothing", "but"], ["nothing", "else"], ["ничего", "кроме"], ["ничего", "больше"], ["больше", "ничего"], ["и", "все"]]

    public init(_ text: String) {
        let words = InstrumentRequest.words(text), readings = InstrumentRequest.readings(words)
        var consumed = Set<Int>()
        for reading in readings { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        // «Без аккордеона», "no harmonica" refuse an instrument, never the chords.
        func isChords(_ index: Int) -> Bool { !consumed.contains(index) && !words[index].hasPrefix("аккордео") && Self.chords.contains { words[index].hasPrefix($0) } }
        // "No chords", «без аккордов» ("no jazz chords" and "no chord changes" are about the harmony).
        for index in words.indices where isChords(index) && InstrumentRequest.negated(words, at: index) {
            let before = index > 0 ? words[index - 1] : "", after = index + 1 < words.count ? words[index + 1] : ""
            if InstrumentRequest.negations.contains(before) || ["any", "the", "or", "и", "or", "никаких"].contains(before), !["change", "progress", "смен"].contains(where: { after.hasPrefix($0) }) { muted.insert(.harmony) }
        }
        let wanted = readings.filter { !$0.negated }
        // "Only a flute", «соло на скрипке», "a sax, no other instruments": a line by itself, without the piano that held the chords under it.
        if wanted.contains(where: { !$0.entry.isKit && $0.entry.family != .bass }), InstrumentRequest.roles(wanted.map(\.entry)).instruments?.chords == nil,
           !words.indices.contains(where: { isChords($0) || BackgroundWish.isPad(words, at: $0) || InstrumentRequest.isSynthWord(words[$0]) || words[$0].hasPrefix("drone") || words[$0].hasPrefix("дрон") }),
           InstrumentRequest.limits(words, to: wanted, in: text) { muted.insert(.harmony) }
        // An instrument, a pad or chords by name: the song is more than its rhythm section.
        guard wanted.allSatisfy({ $0.entry.isKit || InstrumentRequest.isBass($0.entry) }),
              !words.indices.contains(where: { !consumed.contains($0) && (isChords($0) || BackgroundWish.isPad(words, at: $0) || InstrumentRequest.isSynthWord(words[$0]) || ["melod", "мелод", "keys", "клавиш", "voc", "вокал"].contains(where: words[$0].hasPrefix)) && !InstrumentRequest.negated(words, at: $0) }),
              !DrumWish.of(text).inParts, IntroLead.parse(text) == nil else { return }
        let drums = words.indices.filter { !consumed.contains($0) && InstrumentRequest.isBeatWord(words[$0]) && !InstrumentRequest.negated(words, at: $0) } + wanted.filter(\.entry.isKit).map(\.index)
        let basses = words.indices.filter { !consumed.contains($0) && InstrumentRequest.isBassWord(words[$0]) && !InstrumentRequest.negated(words, at: $0) } + wanted.filter { InstrumentRequest.isBass($0.entry) }.map(\.index)
        let rhythm = drums + basses
        guard let last = rhythm.max() else { return }
        // «Чистый грув: только бас и барабаны»: the limit may stand before any of them.
        var limited = (muted.contains(.harmony) || StyleBand.namesPureGroove(words)) && !drums.isEmpty && !basses.isEmpty
        for index in rhythm {
            var back = index - 1
            while back >= 0, index - back <= 3, !InstrumentRequest.isPunctuation(words[back]) {
                if ["only", "just", "только", "лишь", "одни", "один"].contains(words[back]), !Self.changes(words, from: back, to: index) { limited = true }
                back -= 1
            }
        }
        // "Only bass in the verse" is about the verse.
        let parts = ["intro", "verse", "chorus", "bridge", "outro", "drop", "break", "куплет", "припев", "бридж", "вступ", "интро", "аутро", "концовк", "проигрыш", "начал", "конце"]
        if words[(last + 1)...].prefix(4).contains(where: { word in parts.contains { word.hasPrefix($0) } }) { return }
        let after = last + (wanted.first { $0.index == last }?.length ?? 1)
        if after < words.count, InstrumentRequest.onlyAfter.contains(words[after]) { limited = true }
        for index in words.indices where index + 1 < words.count && Self.nothing.contains([words[index], words[index + 1]]) { limited = limited || !drums.isEmpty }
        // "Just a beat" with the chords of a style is no order to leave them out: a style named beside it brings its band.
        guard limited else { return }
        only = true
        muted.formUnion([.harmony, .melody])
        if basses.isEmpty { muted.insert(.bass) }
        if drums.isEmpty { muted.insert(.drums) }
    }

    /// The chords are silent too where the words want nothing but a lead.
    func leaving(alone lead: Bool) -> RhythmOnly {
        guard lead else { return self }
        var result = self
        result.muted.insert(.harmony)
        return result
    }

    private static let changing = ["chang", "replac", "swap", "switch", "edit", "redo", "rewrit", "regenerat", "vary", "modif", "alter", "замен", "помен", "смени", "измен", "перепи", "передел", "обнов", "исправ", "поправ"]
    /// "Change only the bass", «замени только ударные» ask for another bass, not for a song of nothing else: a verb of change up to two words
    /// before the "only" at `from`, or between it and the instrument at `to`.
    static func changes(_ words: [String], from: Int, to: Int) -> Bool {
        let before = words[..<from].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.prefix(2)
        return (before + words[from..<to]).contains { word in changing.contains { word.hasPrefix($0) } }
    }

    /// Mutes the tracks the words leave out: the ones the app wrote, never a locked one or the musician's own. A lead or a background layer
    /// this backing added goes altogether.
    func apply(to project: inout Project, before: Project, repairs: inout [String]) {
        guard !muted.isEmpty else { return }
        let own = AppMusic.ownTracks(before), old = Set(before.tracks.map(\.id))
        for id in project.tracks.filter({ $0.role == .melody && muted.contains(.melody) && !old.contains($0.id) && $0.locked != true }).map(\.id) { try? project.deleteTrack(id) }
        for index in project.tracks.indices where muted.contains(project.tracks[index].role) && project.tracks[index].role != .drums && project.tracks[index].locked != true && !own.contains(project.tracks[index].id) {
            project.tracks[index].mute = true
        }
        repairs.append(NSLocalizedString("The chords are written but muted, as you asked; turn them on in the mixer.", comment: "AI repair"))
    }
}
