import Foundation

// MARK: - 84 · The hand of a style in the chords and the bass
//
// A generated song played one bar of one figure from its first part to its last, the same in all eight variations, and a dense pulse
// was a full chord on every sixteenth. A part now names its variant (`SectionBacking.variety`, `BackingVariety`), plays another one
// in every fourth bar, and a style whose hand is its own (funk, reggae, bossa nova) says so (`SectionBacking.manner`). Songs saved
// before have neither and play as they did.

/// The hand a style plays its chords and bass with, where the texture alone does not say it.
public enum BackingManner: String, Codable, CaseIterable, Sendable {
    /// Funk and its family: the chord on the one, then short syncopated strokes between rests.
    case comping
    /// Reggae: short chords on 2 and 4 over a bass that leaves the one its weight.
    case skank
    /// Bossa nova and samba: the guitar's syncopated chords over the root and the fifth.
    case bossa

    /// The hand of the style the words name; nil for the others.
    static func of(_ words: String, family: StyleHarmony.Family, genre: BeatPreset.Genre?) -> BackingManner? {
        switch family {
        case .bossa: return .bossa
        case .reggae: return StyleTempo.isSka(words) ? nil : .skank
        case .funk:
            // Disco keeps its chords between the beats.
            let text = RulesBackingComposer.positiveGenreWords(words)
            return text.contains { $0.hasPrefix("disco") || $0.hasPrefix("диско") } ? nil : .comping
        default: return genre == .funk || genre == .afro ? .comping : nil
        }
    }
}

/// 84 · The textures and the bass a style's songs are played with. The composer took the first pair of the genre for every request and
/// every variation; the words' own style comes first, and each variation moves on.
extension RulesBackingComposer {
    static func pairs(_ words: String, family: StyleHarmony.Family, genre: BeatPreset.Genre, project: Project) -> [(texture: ChordTexture, bass: BassStyle)] {
        let list = RulesBackingComposer.positiveGenreWords(words)
        func names(_ keys: [String]) -> Bool { list.indices.contains { index in keys.contains { StyleBand.starts(Array(list[index...]), key: $0) } } }
        // The ripple belongs to a handpan.
        if project.scale?.layout != nil || SoftBeats.namesHandpan(words) { return genre == .acoustic || genre == .world ? [(.handpan, .ostinato), (.handpan, .rootFifth), (.handpan, .held)] : pairs(for: genre) }
        if names(["ballad*", "баллад*"]) { return [(.broken, .rootFifth), (.arpeggio, .held), (.arpeggio, .rootFifth), (.broken, .held)] }
        if names(["waltz*", "вальс*", "lullab*", "колыбельн*"]) { return [(.arpeggio, .rootFifth), (.broken, .held), (.broken, .rootFifth), (.arpeggio, .held)] }
        if StyleTempo.isSka(words) { return [(.offbeat, .walking), (.offbeat, .eighths)] }
        switch family {
        case .bossa: return [(.broken, .rootFifth)]
        case .reggae: return [(.offbeat, .syncopated), (.offbeat, .rootFifth)]
        case .chanson, .folk: return [(.strum, .rootFifth), (.broken, .rootFifth), (.arpeggio, .rootFifth)]
        case .cinematic: return [(.arpeggio, .held), (.pad, .held), (.broken, .held)]
        case .ambient: return [(.pad, .held), (.arpeggio, .held), (.broken, .held)]
        default: return pairs(for: genre)
        }
    }
}

/// Which figure variant a part plays, written into `SectionBacking.variety`: one variant for a kind of part (a verse that returns plays
/// what it played), another for the next kind, and each "Try again" starts on another one.
enum BackingVariety {
    /// Marks a value that is the variant itself, not a seed.
    static let direct: UInt64 = 1 << 40

    static func value(words: String, variation: Int, part: String) -> UInt64 {
        let kind = ["v", "c", "b", "p", "i", "o", "s", "k"].firstIndex(of: StyleForms.letter(part)) ?? 0
        return direct | UInt64((Int(StyleHarmony.seed(words) % 6) + max(0, variation) + kind) % BackingRender.variantCount)
    }

    static func variant(_ value: UInt64?) -> Int? { value.flatMap { $0 & direct != 0 ? Int($0 & 0xff) % BackingRender.variantCount : nil } }
}

extension BackingRender {
    /// The bar's figure in a part that names its variant; `turn` is every fourth bar, which answers the three before it, and `moved`
    /// every second bar of a chord that lasts longer: its upper notes move on.
    static func composed(_ texture: ChordTexture, _ energy: SectionEnergy, variant: Int, manner: BackingManner?, turn: Bool, moved: Bool) -> [Hit] {
        let v = (variant + (turn ? 2 : 0)) % variantCount
        var hits: [Hit]
        switch (texture, manner) {
        case (.offbeat, .comping?): hits = read(comping[energy] ?? [], v)
        case (.offbeat, .skank?): hits = read(skank[energy] ?? [], v)
        case (.broken, .bossa?): hits = read(bossa[energy] ?? [], v)
        case (.pulse, _): hits = read(pulse[energy] ?? [], v)
        case (.broken, nil) where energy != .calm: hits = read(energy == .dense ? broken : brokenVerse, v)
        case (.arpeggio, _) where energy == .normal: hits = read(arpeggioVerse, v)
        default: hits = figure(texture, energy, variant: v)
        }
        if moved { hits = hits.map { hit in
            guard case .tone(let index) = hit.pick, index > 0 else { return hit }
            var next = hit; next.pick = .tone(index + 1); return next
        } }
        return hits
    }

    /// A bar in sixteenths: C the chord, u its upper notes, t its top note, a digit that note of it, a dot a rest; each rings to the next stroke, at most two
    /// sixteenths between the beats and four on them.
    private static func read(_ bars: [String], _ variant: Int) -> [Hit] {
        guard !bars.isEmpty else { return [] }
        let marks = Array(bars[variant % bars.count]), steps = marks.indices.filter { marks[$0] != "." }
        return steps.enumerated().map { index, step in
            let next = index + 1 < steps.count ? steps[index + 1] : 16, full = marks[step] == "C"
            if let tone = marks[step].wholeNumberValue { return Hit(step: step, length: max(1, min(4, next - step)), pick: .tone(tone), accent: step == 0 ? 6 : step % 4 == 0 ? 0 : -6) }
            return Hit(step: step, length: max(1, min(full ? 4 : 2, next - step)), pick: full ? .chord : marks[step] == "t" ? .tone(-1) : .upper,
                       accent: step == 0 ? 6 : full ? 2 : step % 4 == 0 ? -2 : -8)
        }
    }

    /// Full chords lean on the beats, lighter notes answer between them, never more than eighths and a pushed sixteenth.
    private static let pulse: [SectionEnergy: [String]] = [
        .calm: ["C.......u.......", "C...u...C...u...", "C.....u.....u...", "C.......C...u...", "C...u.......u...", "C.....C.....u..."],
        .normal: ["C...u.t.C...u.t.", "C..C..C.C...u...", "C...u...C..u..u.", "C.t.u.t.C.t.u.t.", "C.....C.u...C...", "C..u..C...u.C..."],
        .dense: ["C.t.C.t.C.t.C.t.", "C..u..C.t.C.u.t.", "C.u.C.tuC.u.C.t.", "C.t.u.C.t.C.u.t.", "C..C..C.C..C..u.", "C.u.t.C.C.u.t.u."],
    ]
    /// A broken chord in a full part moves in eighths; it struck the same top note on every second sixteenth.
    private static let broken = ["0.2.1.2.0.2t1.2.", "0..2..1.0.2.1.t.", "0.1.2.t.2.1.0.1.", "0.21.2.10.2.1.2.", "0.2.t.2.0.21..2.", "0..1..2.t.2.1.2."]
    /// In a verse the fingers leave holes, each variant others.
    private static let brokenVerse = ["0.2.1.2.0.2.1.2.", "0...2.1.0.2.1...", "0.2.t...1.2.t...", "0..2..1...2.1...", "0.1.2...0.1.t.2.", "0...1.2.t...2.1."]
    private static let arpeggioVerse = ["0.1.2.3.2.1.0.1.", "0.2.1.3...2.1...", "0...1.2.3.2.1...", "0..1..2.3...2.1.", "3.2.1.0...1.2.3.", "0.1.2...3.2.1..."]
    private static let comping: [SectionEnergy: [String]] = [
        .calm: ["C.......u..u....", "C.....u.....u...", "C..u..........u.", "C.........u.u...", "C...u.....u.....", "C.....u.u......."],
        .normal: ["C..u..u...u..u..", "C.....uu..u...u.", "C.u....u..u..u..", "C..u...u.u....u.", "C...u..u..uu....", "C.uu......u..uu."],
        .dense: ["C..u.uu...u.uu..", "C.uu..u.u..u..uu", "C..uu.u..uu..u.u", "C.u..uu.C.u..uu.", "C..u..uuC..u.u..", "C.uu.u..C.uu..u."],
    ]
    private static let skank: [SectionEnergy: [String]] = [
        .calm: ["....u.......u...", "....u.......u.u.", "....u.....u.u...", "....uu......u...", "....u.......uu..", "....u.u.....u..."],
        .normal: ["....uu......uu..", "....u.......u.u.", "....u.u.....u...", "....uu......u.u.", "....u.....u.uu..", "..u.uu......uu.."],
        .dense: ["..u.uu....u.uu..", "....uu.u....uu..", "..u.u.u...u.u.u.", "....uu....u.uu.u", "..u.uu....u.u.u.", "....u.uu....u.uu"],
    ]
    private static let bossa: [SectionEnergy: [String]] = [
        .calm: ["C.....u.....u...", "C..u.......u....", "C.....u..u......", "C...u.....u.....", "C.......u..u....", "C..u......u....."],
        .normal: ["C..u..u...u..u..", "C.....u..u..u...", "C..u...u..u...u.", "C...u..u....u.u.", "C..u..u.u...u...", "C.u...u...u..u.."],
        .dense: ["C..u..u.u.u..u..", "C.u..u.u..u..u..", "C..u..uu..u.u.u.", "C.u.u..u..u..uu.", "C..u.u..u..u.u..", "C.u..uu.u..u..u."],
    ]

    /// The bass's bar in a part that names its variant.
    static func composedBass(_ style: BassStyle, _ energy: SectionEnergy, variant: Int, manner: BackingManner?, turn: Bool) -> [BassHit] {
        let v = (variant + (turn ? 1 : 0)) % variantCount
        guard manner == .bossa, style == .rootFifth else { return bassFigure(style, energy, variant: v) }
        // The dotted figure on 1, the end of 2, 3 and the end of 4.
        let bars: [[(Int, Int, BassTone, Int)]] = [
            [(0, 6, .root, 4), (6, 2, .root, -6), (8, 6, .fifth, 0), (14, 2, .fifth, -6)], [(0, 6, .root, 4), (6, 2, .fifth, -6), (8, 6, .fifth, 0), (14, 2, .root, -6)],
            [(0, 8, .root, 4), (8, 6, .fifth, 0), (14, 2, .fifth, -6)], [(0, 6, .root, 4), (6, 2, .fifth, -6), (8, 8, .octave, -2)],
            [(0, 6, .root, 4), (6, 2, .root, -6), (8, 8, .fifth, 0)], [(0, 6, .root, 4), (6, 2, .octave, -6), (8, 6, .fifth, 0), (14, 2, .root, -6)],
        ]
        let bar = energy == .calm ? [(0, 8, .root, 2), v % 2 == 0 ? (8, 8, .fifth, 0) : (8, 6, .fifth, 0)] : bars[v]
        return bar.map { BassHit(step: $0.0, length: $0.1, tone: $0.2, accent: $0.3) }
    }

    // MARK: The voicing on its instrument

    /// A pitch moved by octaves into what the instrument has recorded.
    static func folded(_ pitch: Int, into reach: ClosedRange<Int>) -> Int {
        var pitch = pitch
        while pitch < reach.lowerBound, pitch + 12 <= reach.upperBound { pitch += 12 }
        while pitch > reach.upperBound, pitch - 12 >= reach.lowerBound { pitch -= 12 }
        return pitch
    }

    /// The chord as its instrument plays it: inside its range, only the root and the fifth below C3 (a third there is a rumble), and no
    /// tone a semitone and an octave under another one: the root the bass plays anyway, or the added tone, stays out.
    static func fitted(_ pitches: [Int], reach: ClosedRange<Int>, root: Int, hasBass: Bool) -> [Int] {
        func above(_ pitch: Int) -> Int { ((pitch - root) % 12 + 12) % 12 }
        var tones = Set(pitches.map { folded($0, into: reach) })
        func thin() {
            for low in tones.sorted() where tones.count > 3 && tones.contains(low) && tones.contains(low + 13) {
                // The third and the seventh name the chord; the root goes before them where a bass plays it.
                let high = low + 13, names = [3, 4, 10, 11]
                if !names.contains(above(high)), above(high) != 0 || hasBass || tones.contains(where: { $0 < high && above($0) == 0 }) { tones.remove(high) }
                else if !names.contains(above(low)), above(low) != 0 || hasBass { tones.remove(low) }
            }
        }
        thin()
        if tones.count > 1 {
            for tone in tones.sorted() where tone < 48 && ![0, 7].contains(above(tone)) && tone + 12 <= reach.upperBound { tones.remove(tone); tones.insert(tone + 12) }
            // What is left of a third under C3 (a fifth and its seventh, a root and its third): the root stays, the other goes up.
            for low in tones.sorted() where low < 48 && tones.contains(low) {
                guard let near = (low + 1...low + 4).first(where: tones.contains) else { continue }
                let moved = above(low) == 0 ? near : low
                if moved + 12 <= reach.upperBound { tones.remove(moved); tones.insert(moved + 12) }
            }
        }
        thin()
        return tones.sorted()
    }

    // MARK: Swing

    /// A tick of a straight bar in a part that swings: the middle of each beat moves to `ratio` of it (2/3 is a triplet).
    static func swung(_ tick: Int, ratio: Double) -> Int {
        guard ratio > 0.5, ratio < 0.8 else { return tick }
        let place = Double(tick % ppq) / Double(ppq), beat = tick - tick % ppq
        let moved = place <= 0.5 ? place * ratio / 0.5 : ratio + (place - 0.5) * (1 - ratio) / 0.5
        return beat + Int((moved * Double(ppq)).rounded())
    }

    /// The notes of a part in its swing (`SectionBacking.swing`), beginnings and ends.
    static func swung(_ notes: [CompiledNote], in sections: [Section]) -> [CompiledNote] {
        guard sections.contains(where: { $0.backing?.swing != nil }) else { return notes }
        return notes.map { note in
            guard let ratio = section(at: note.tick, in: sections)?.backing?.swing else { return note }
            var moved = note
            moved.tick = swung(note.tick, ratio: ratio)
            moved.duration = max(1, swung(note.tick + note.duration, ratio: ratio) - moved.tick)
            return moved
        }
    }
}
