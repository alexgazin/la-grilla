import Foundation

// MARK: - 84 · The drummers' phrases, levelled and chosen by what they play
//
// The Groove MIDI Dataset was played on several electronic kits: on one the kick's pad answers so softly that its median stroke is
// 34 beside a snare of 106, on another half of the snares are cut off at 127, and most drummers sit 10 to 25 ms ahead of the click.
// `prepared` takes those faults of the recording out once, when the file is read. What a phrase plays (a backbeat, a half-time feel, a
// snare between the beats, straight or in triplets, how many strokes) is read from its hits (`PhraseShape`), and `PhraseDemand` says
// which of them a style takes: at 69 BPM a pop drummer's phrase at double speed put the snare between all beats of a piano ballad.

extension DrumPhrases {
    /// The phrases with the recording's faults taken out: doubled strokes, the constant distance from the beat, a kick far below
    /// the snare, strokes cut off at the top.
    static func prepared(_ phrases: [DrumPhrase]) -> [DrumPhrase] {
        var kicks: [Int: [Int]] = [:], snares: [Int: [Int]] = [:]
        for phrase in phrases { for hit in phrase.hits {
            if hit.pad == 0 { kicks[phrase.drummer, default: []].append(hit.velocity) }
            if hit.pad == 1, hit.velocity >= 60 { snares[phrase.drummer, default: []].append(hit.velocity) }
        } }
        // How far a drummer's kick usually lies under his snare, for a phrase with too few strokes to tell.
        let usual = kicks.keys.reduce(into: [Int: (kick: Int, snare: Int)]()) { result, drummer in
            if let kick = median(kicks[drummer] ?? []), let snare = median(snares[drummer] ?? []) { result[drummer] = (kick, snare) }
        }
        return phrases.map { phrase in
            let even = onBeat(merged(phrase.hits, bpm: phrase.bpm), bpm: phrase.bpm, length: phrase.length)
            // Moved strokes can meet: they are merged once more.
            let hits = levelled(merged(even, bpm: phrase.bpm), of: phrase, usual: usual[phrase.drummer])
            return DrumPhrase(id: phrase.id, style: phrase.style, sub: phrase.sub, kind: phrase.kind, drummer: phrase.drummer, bpm: phrase.bpm, bars: phrase.bars,
                              take: phrase.take, seq: phrase.seq, density: phrase.density, velocity: phrase.velocity, hits: hits)
        }
    }

    static func median(_ values: [Int]) -> Int? { values.isEmpty ? nil : values.sorted()[values.count / 2] }

    /// Two strokes of one pad within 30 ms are one stroke the pad sent twice: the louder stays. A soft grace note before a stroke is a flam.
    static func merged(_ hits: [DrumPhrase.Hit], bpm: Int) -> [DrumPhrase.Hit] {
        let near = 30 * bpm * ppq / 60_000, grace = 18 * bpm * ppq / 60_000 + 1
        var result: [DrumPhrase.Hit] = [], last: [Int: Int] = [:]
        for hit in hits.sorted(by: { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }) {
            if let index = last[hit.pad], hit.tick - result[index].tick < near {
                let first = result[index], flam = hit.tick - first.tick >= grace && first.velocity * 2 < hit.velocity
                if !flam { if hit.velocity > first.velocity { result[index] = hit }; continue }
            }
            last[hit.pad] = result.count
            result.append(hit)
        }
        return result
    }

    /// The phrase on the band's beat: the median distance of its kick and snare from the beats goes, the feel around it stays, and a
    /// kick or snare on a beat is at most 15 ms away from it.
    static func onBeat(_ hits: [DrumPhrase.Hit], bpm: Int, length: Int) -> [DrumPhrase.Hit] {
        func off(_ tick: Int) -> Int { (tick + ppq / 2) % ppq - ppq / 2 }
        func isMain(_ hit: DrumPhrase.Hit) -> Bool { hit.pad <= 1 && hit.velocity >= 40 && abs(off(hit.tick)) < ppq / 8 }
        // A stroke at tick 0 may have been cut there from before the bar line: it tells nothing.
        let mains = hits.filter { isMain($0) && $0.tick > 0 }.map { off($0.tick) }
        let shift = mains.count >= 4 ? median(mains) ?? 0 : 0, limit = 15 * bpm * ppq / 60_000
        return hits.map { hit in
            var tick = hit.tick == 0 ? 0 : hit.tick - shift
            if isMain(hit), abs(off(max(0, tick))) > limit, tick > 0 { tick += (off(tick) > 0 ? limit : -limit) - off(tick) }
            return DrumPhrase.Hit(tick: min(length - 1, max(0, tick)), pad: hit.pad, velocity: hit.velocity)
        }.sorted { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }
    }

    /// The kick near the snare (a jazz drummer feathers his: it stays further below), and the loudest strokes under the top with a
    /// few steps between them. Every pad keeps its own dynamics: it is scaled, not flattened.
    static func levelled(_ hits: [DrumPhrase.Hit], of phrase: DrumPhrase, usual: (kick: Int, snare: Int)?) -> [DrumPhrase.Hit] {
        let kicks = hits.filter { $0.pad == 0 }.map(\.velocity), snares = hits.filter { $0.pad == 1 && $0.velocity >= 60 }.map(\.velocity)
        let kick = kicks.count >= 4 ? median(kicks) : [median(kicks), usual?.kick].compactMap { $0 }.min(), snare = snares.count >= 4 ? median(snares) : usual?.snare
        let soft = phrase.style == "jazz"
        let target = max(kick ?? 0, (snare ?? 0) - (soft ? 32 : 12))
        var result = hits
        if let kick, kick > 0, target > kick {
            for index in result.indices where result[index].pad == 0 {
                let value = result[index].velocity
                let raised = value <= kick ? Double(value) * Double(target) / Double(kick) : Double(target) + Double(value - kick) * Double(127 - target) / Double(max(1, 127 - kick))
                result[index] = .init(tick: result[index].tick, pad: 0, velocity: min(127, Int(raised.rounded())))
            }
        }
        let sorted = result.map(\.velocity).sorted()
        guard !sorted.isEmpty else { return result }
        let top = sorted[min(sorted.count - 1, sorted.count * 95 / 100)], ceiling = soft ? 100 : 112
        guard top > ceiling else { return result }
        let scale = Double(ceiling) / Double(top), dice = FeelDice(base: UInt64(phrase.take &* 8191 &+ phrase.seq &+ 1))
        return result.map { hit in
            // The pad's top is where many different strokes were cut off.
            let spread = hit.velocity >= 122 ? dice.unit(tick: hit.tick, pitch: hit.pad, salt: 3) * 12 : 0
            return .init(tick: hit.tick, pad: hit.pad, velocity: min(126, max(1, Int(((Double(hit.velocity) - spread) * scale + (hit.velocity >= 122 ? 4 : 0)).rounded()))))
        }
    }
}

/// 84 · What a phrase plays at the speed the song takes it.
struct PhraseShape {
    /// Bars with the snare on 2 and 4, on 3 alone, between the beats, and without a strong one.
    var backbeat = 0, half = 0, between = 0, bare = 0, bars = 0
    var hitsPerBar = 0.0
    /// Where the strokes between the beats fall: the share in the last triplet, of those near the middle; nil with too few to tell.
    var swung: Double?

    init(_ phrase: DrumPhrase, scale: Double) {
        bars = max(1, Int((Double(phrase.length) * scale / Double(barTicks)).rounded()))
        hitsPerBar = Double(phrase.hits.count) / Double(bars)
        var strong = Array(repeating: Set<Int>(), count: bars)
        var late = 0, middle = 0
        for hit in phrase.hits {
            let step = Int((Double(hit.tick) * scale / Double(barTicks / 16)).rounded())
            if [1, 4, 5].contains(hit.pad), hit.velocity >= 55, step / 16 < bars { strong[step / 16].insert(step % 16) }
            guard [1, 2, 3, 10, 11, 14].contains(hit.pad) else { continue }
            let place = Double(hit.tick % ppq) / Double(ppq)
            if place > 0.58, place < 0.72 { late += 1 } else if place > 0.42, place <= 0.58 { middle += 1 }
        }
        for steps in strong {
            if steps.isEmpty { bare += 1 }
            else if steps.contains(4), steps.contains(12) { backbeat += 1 }
            else if steps.contains(8), !steps.contains(4), !steps.contains(12) { half += 1 }
            else if steps.intersection([2, 6, 10, 14]).count >= 2, steps.isDisjoint(with: [4, 12]) { between += 1 }
        }
        if late + middle >= phrase.bars { swung = Double(late) / Double(max(1, late + middle)) }
    }

    /// The share of its bars with a backbeat, a half-time snare or none.
    var steady: Double { Double(backbeat + half + bare) / Double(bars) }
    var offbeat: Double { Double(between) / Double(bars) }
}

/// 84 · What a song takes from the drummers: the same in every part.
struct PhraseDemand {
    /// The snare keeps 2 and 4, or 3: everywhere but in the styles whose snare plays around the beat.
    var steady = false
    /// A ballad, an ambient or an acoustic song: no phrase at double speed, few strokes, soft ones.
    var gentle = false
    /// The words or the band themselves are quiet (a ballad, ambient), not only the beat's acoustic genre.
    var quiet = false
    /// In triplets (a shuffle, swing) or straight, like the rest of the band; nil takes both.
    var swung: Bool?
    /// Strokes in a bar a calm song has at most.
    static let calmHits = 13.0

    static let around: Set<String> = ["jazz", "latin", "afrocuban", "afrobeat", "neworleans", "reggae", "country"]
    static let quietBands: Set<String> = ["ballad", "rock-ballad", "metal-ballad", "ambient", "chillout", "classical", "cinematic", "dream-pop"]
    private static let quietWords = ["ballad", "баллад", "lullab", "колыбельн", "ambient", "эмбиент", "амбиент", "new age", "нью эйдж", "нью-эйдж", "meditat", "медитат", "chillout", "chill out", "чилаут", "чиллаут"]

    init() {}

    init(words: String, styles: [String], bpm: Double, genre: BeatPreset.Genre?) {
        let text = RulesBackingComposer.positiveGenreWords(words).joined(separator: " ")
        func has(_ keys: [String]) -> Bool { keys.contains { text.contains($0) } }
        let fastPunk = bpm > 155 && has(["punk", "панк", "hardcore", "хардкор", "thrash", "трэш"])
        steady = !Self.around.contains(styles.first ?? "") && !fastPunk
        let band = StyleBand.band(for: words)?.id
        quiet = !fastPunk && (band.map(Self.quietBands.contains) == true || has(Self.quietWords))
        gentle = quiet || !fastPunk && genre == .acoustic
        swung = Self.swings(words, styles: styles)
    }

    /// Whether the band swings: a shuffle, a blues, swing and the jazz that swings do; every other style plays straight. The styles of the
    /// Caribbean and Africa mix both.
    static func swings(_ words: String, styles: [String] = []) -> Bool? {
        if let feel = MusicStyleProfile.resolve(words: words)?.feel { return feel == .swing || feel == .shuffle }
        let text = RulesBackingComposer.positiveGenreWords(words).joined(separator: " ")
        func has(_ keys: [String]) -> Bool { keys.contains { text.contains($0) } }
        if has(["straight", "ровн"]) { return false }
        if has(["shuffle", "шаффл", "swing", "свинг", "boogie", "буги", "rockabilly", "рокабилли", "bebop", "бибоп", "big band", "биг бэнд", "blues", "блюз"]) { return true }
        if styles.first == "jazz" { return !["modern-jazz"].contains(StyleBand.band(for: words)?.id ?? "") }
        return ["afrocuban", "afrobeat", "neworleans", "reggae"].contains(styles.first ?? "") ? nil : false
    }

    /// Whether the song may play a phrase of this shape.
    func takes(_ shape: PhraseShape) -> Bool {
        if (steady || gentle), shape.offbeat > 0.25 { return false }
        if gentle, shape.steady < 0.5 { return false }
        if let swung, let late = shape.swung, swung ? late < 0.5 : late > 0.55 { return false }
        return true
    }

    /// How far a phrase is from what the song asks for, in the unit of `DrumPhrases.beat`'s cost.
    func cost(_ shape: PhraseShape) -> Double {
        (takes(shape) ? 0 : 6) + (steady ? 1 - shape.steady : 0) + (gentle ? 0.15 * max(0, shape.hitsPerBar - Self.calmHits) : 0)
    }

    /// A calm song's strokes: no louder than its ballad allows, and where a bar has too many, the softest between the eighths go.
    func calmed(_ hits: [DrumEvent], atMost most: Int = Int(PhraseDemand.calmHits)) -> [DrumEvent] {
        guard gentle, !hits.isEmpty else { return hits }
        let sorted = hits.map(\.velocity).sorted(), top = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
        let scale = min(1, 98 / Double(max(1, top)))
        var kept: [DrumEvent] = []
        for (_, bar) in Dictionary(grouping: hits, by: { ($0.tick + 60) / barTicks }).sorted(by: { $0.key < $1.key }) {
            let spare = bar.count - most
            func weight(_ hit: DrumEvent) -> Int { hit.velocity + (hit.pad == 0 || hit.pad == 1 && hit.velocity >= 55 ? 200 : 0) + (abs((hit.tick + 240) % 480 - 240) < 70 ? 60 : 0) }
            let dropped = spare > 0 ? Set(bar.sorted { weight($0) == weight($1) ? $0.tick > $1.tick : weight($0) < weight($1) }.prefix(spare).map(\.id)) : []
            kept += bar.filter { !dropped.contains($0.id) }
        }
        return kept.map { var hit = $0; hit.velocity = max(1, Int((Double(hit.velocity) * scale).rounded())); return hit }.sorted { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }
    }
}
