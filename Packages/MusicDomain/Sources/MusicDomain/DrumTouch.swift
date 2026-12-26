import Foundation

// MARK: - 85 · How the drums are played: ghost strokes, swing, the snare's place
//
// Andrey, a handpan player and a teacher: "It is natural to keep tapping so as not to lose the rhythm. Keeping rests is harder than
// tapping constantly. Many strokes, strong ones and weak ones: that tells playing from a program that keeps perfect rests."
//
// The strokes in the patterns are not rewritten. `DrumTouchPlayer` plays them inside `Compiler.notes`, so playback, "Listen", every
// export of sound and the MIDI file agree, and setting the touch back brings the old playing back.

/// How the drums of a song are played. Nil values leave the playing as written.
public struct DrumTouch: Codable, Equatable, Sendable {
    /// Quiet strokes between the main ones: 0 none, 1 a dense net.
    public var ghosts: Double?
    /// Where the second of two sixteenths falls: 0.5 straight … 0.75. In a groove of triplets the second of two eighths.
    public var swing: Double?
    /// The snare on the back beat, in milliseconds: −30 ahead … +30 behind.
    public var snareOffset: Double?

    public init(ghosts: Double? = nil, swing: Double? = nil, snareOffset: Double? = nil) {
        self.ghosts = ghosts; self.swing = swing; self.snareOffset = snareOffset
    }

    public static let ghostRange = 0.0...1.0, swingRange = 0.5...0.75, snareOffsetRange = -30.0...30.0

    /// Nothing is changed.
    public var isNeutral: Bool { ghosts == nil && swing == nil && (snareOffset ?? 0) == 0 }
    /// The value a song stores: nil when nothing is changed.
    public var stored: DrumTouch? { isNeutral ? nil : self }

    public var isValid: Bool {
        func fits(_ value: Double?, _ range: ClosedRange<Double>) -> Bool { value.map { $0.isFinite && range.contains($0) } ?? true }
        return fits(ghosts, Self.ghostRange) && fits(swing, Self.swingRange) && fits(snareOffset, Self.snareOffsetRange)
    }
    func validate() throws { guard isValid else { throw MusicError.invalidProject } }

    /// Where the second of a pair falls in the drums as they are written: the swing control starts from there. Nil when no drum plays.
    public static func writtenSwing(of project: Project) -> Double? {
        guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return nil }
        let used = Set(drums.clips.filter { $0.muted != true }.map(\.patternID))
        let ticks = project.patterns.filter { used.contains($0.id) }.flatMap(\.drums).map(\.tick)
        guard !ticks.isEmpty else { return nil }
        if let triplets = SongFinish.swing(of: project) { return triplets }
        let span = ppq / 2, off = ticks.map { $0 % span }.filter { $0 * 100 > span * 42 && $0 * 100 < span * 77 }
        return min(swingRange.upperBound, max(swingRange.lowerBound, DrumTouchPlayer.Grooves.settled(off, of: ticks.count, span: span) ?? 0.5))
    }

    /// Everything beside the notes and the parts that the touch reads: part of the signature of a cached compilation.
    struct Reading: Equatable, Sendable {
        let touch: DrumTouch, kit: String?, own: Set<UUID>, chosen: Bool, tempo: Double?, names: [String?]
        init?(_ project: Project) {
            guard let touch = project.drumTouch, !touch.isNeutral else { return nil }
            self.touch = touch
            kit = HandDrums.kit(of: project)
            own = touch.ghosts == nil ? [] : AppMusic.programmedBeats(project)
            chosen = AppMusic.choseGhosts(project)
            tempo = (touch.snareOffset ?? 0) == 0 ? nil : project.bpm
            names = touch.swing == nil ? [] : project.tracks.map(\.name)
        }
    }
}

// MARK: - Loudness of the recorded kits

/// What a velocity means in loudness on a recorded kit. The recordings come in two to eight layers, some of them 15 dB apart, so a soft
/// stroke of one drum is as loud as a hard one of another. The kit in the app and its full pack change layers at different velocities, and a
/// song does not know which of them will play it: a ghost is placed where it lies under the accents in both.
struct KitLoudness: Sendable {
    /// By recording (the kit in the app, its full pack), pad and velocity; velocity 0 is silence.
    let levels: [[[Double]]]

    /// A kit without recordings: a synthesized or built-in one gets louder with the velocity alone.
    static let plain = KitLoudness([[:]])

    static func of(_ kit: String?) -> KitLoudness { kit.flatMap { all[$0] } ?? plain }

    init(_ recordings: [[Int: [(top: Int, level: Double)]]]) {
        levels = recordings.map { layers in
            (0..<16).map { pad in
                (0..<128).map { velocity in
                    guard velocity > 0 else { return -120 }
                    let steps = layers[pad] ?? []
                    guard let layer = steps.first(where: { velocity <= $0.top }) ?? steps.last else { return -30 + 30 * log10(Double(velocity) / 100) }
                    return layer.level + 24 * log10(Double(velocity) / 100)
                }
            }
        }
    }

    /// The loudness of a stroke in each recording.
    func level(_ pad: Int, _ velocity: Int) -> [Double] { levels.map { $0[min(15, max(0, pad))][min(127, max(0, velocity))] } }

    /// How far a stroke lies under `accents`, on average over the recordings.
    func depth(_ pad: Int, _ velocity: Int, under accents: [Double]) -> Double { zip(accents, level(pad, velocity)).map { $0 - $1 }.reduce(0, +) / Double(levels.count) }

    /// The velocity that lies nearest to `depth` dB under `accents` in every recording, and by how much it misses in the worst: at least `least`
    /// under them, and not so far that nobody hears it. Nil where the layers leave no such place.
    func place(_ pad: Int, depth: Double, under accents: [Double], least: Double, atMost limit: Int) -> (velocity: Int, miss: Double)? {
        let pad = min(15, max(0, pad))
        var best: (velocity: Int, miss: Double)?, cost = Double.infinity
        for velocity in 14...max(14, min(127, limit)) {
            var sum = 0.0, miss = 0.0, near = Double.infinity
            for (table, accent) in zip(levels, accents) {
                let under = accent - table[pad][velocity], off = abs(under - depth)
                sum += off + 4 * max(0, least - under) + 2 * max(0, under - 21)
                miss = max(miss, off); near = min(near, under)
            }
            if near >= least - 1, sum <= cost { cost = sum; best = (velocity, miss) }
        }
        return best
    }

    /// Per kit and pad: the highest velocity of each recorded layer and its loudness (LUFS) at velocity 100. "+" is the kit's full pack.
    private static let measured: [String: String] = [
        "kit-studio": "0 60:-52.1 104:-30.0 127:-24.3 | 1 60:-59.7 104:-40.3 127:-27.5 | 2 60:-69.5 104:-53.7 127:-41.0 | 3 60:-59.0 104:-46.4 127:-29.8 | 5 60:-52.9 104:-39.0 127:-35.1 | 6 60:-54.7 104:-37.3 127:-30.3 | 8 60:-46.4 104:-30.9 127:-25.7 | 9 60:-46.1 104:-38.7 127:-31.3 | 10 60:-63.0 104:-50.8 127:-46.2 | 11 127:-42.0 | 12 60:-55.3 104:-40.6 127:-28.8 | 13 60:-61.6 104:-49.1 127:-40.1 | 14 127:-44.4 | 15 60:-61.0 104:-49.7 127:-40.3",
        "kit-studio+": "0 16:-57.2 48:-45.6 96:-34.7 127:-29.1 | 1 16:-64.4 32:-56.7 48:-50.3 64:-46.9 80:-43.6 96:-39.8 112:-35.6 127:-31.9 | 2 16:-74.1 48:-63.3 96:-57.8 127:-45.0 | 3 16:-63.7 48:-56.4 96:-50.8 127:-34.4 | 5 16:-66.1 32:-54.8 48:-51.5 64:-46.5 80:-42.8 96:-41.6 112:-39.5 127:-38.0 | 6 16:-61.3 32:-54.5 48:-49.1 64:-44.2 80:-41.0 96:-38.7 112:-36.1 127:-34.9 | 8 16:-52.6 32:-45.9 48:-39.8 64:-37.0 80:-35.1 96:-33.2 112:-31.2 127:-29.9 | 9 16:-51.4 80:-43.2 127:-36.5 | 10 16:-67.2 80:-55.4 127:-50.3 | 11 127:-45.7 | 12 16:-60.1 80:-44.0 127:-33.2 | 13 16:-66.1 80:-52.8 127:-44.8 | 14 127:-48.6 | 15 16:-65.6 80:-54.1 127:-44.9",
        "kit-rock": "0 60:-46.6 104:-34.7 127:-25.1 | 1 60:-43.6 104:-32.2 127:-22.5 | 2 60:-47.9 104:-39.3 127:-32.3 | 3 60:-39.9 104:-33.6 127:-26.7 | 5 60:-51.4 104:-33.1 127:-32.1 | 6 60:-39.0 104:-29.5 127:-23.4 | 7 60:-39.9 104:-32.5 127:-24.6 | 8 60:-41.0 104:-29.0 127:-22.2 | 9 60:-40.1 104:-34.0 127:-28.2 | 10 60:-47.7 104:-37.0 127:-28.2 | 15 60:-43.2 104:-32.2 127:-31.0",
        "kit-rock+": "0 16:-56.7 32:-52.8 48:-48.9 64:-45.8 80:-43.6 96:-40.7 112:-38.2 127:-36.2 | 1 16:-51.4 32:-47.0 48:-47.1 64:-42.9 80:-39.1 96:-37.8 112:-34.8 127:-33.5 | 2 16:-59.1 32:-59.1 48:-55.1 64:-53.9 80:-49.4 96:-47.8 112:-43.7 127:-42.8 | 3 16:-50.8 32:-47.1 48:-44.8 80:-42.1 96:-40.4 127:-37.4 | 5 16:-62.9 48:-49.3 96:-44.2 127:-42.9 | 6 16:-49.9 32:-44.0 48:-42.9 64:-40.4 96:-38.0 112:-36.4 127:-34.4 | 7 16:-51.2 32:-45.5 48:-43.7 80:-41.6 96:-38.0 127:-35.7 | 8 16:-52.1 32:-49.2 48:-45.6 64:-42.7 80:-40.2 96:-37.1 112:-35.1 127:-33.3 | 9 16:-50.9 32:-48.6 64:-44.3 96:-41.2 127:-39.6 | 10 16:-56.7 32:-52.0 48:-48.3 64:-48.1 80:-46.9 96:-42.0 112:-41.1 127:-39.2 | 15 16:-54.2 48:-48.1 96:-43.8 127:-42.6",
        "kit-lofi": "0 60:-37.7 104:-31.0 127:-27.0 | 1 60:-46.7 104:-41.1 127:-31.3 | 2 60:-67.5 104:-58.8 127:-51.5 | 3 60:-57.9 104:-52.0 127:-48.2 | 5 60:-60.1 104:-52.6 127:-48.4 | 6 60:-43.6 104:-39.1 127:-33.7 | 7 60:-44.5 104:-41.1 127:-36.6 | 8 60:-47.6 104:-41.0 127:-38.8",
        "kit-lofi+": "0 24:-43.8 48:-41.7 72:-37.2 96:-35.0 112:-33.5 127:-32.1 | 1 24:-52.9 48:-51.3 72:-47.5 96:-44.6 112:-42.7 127:-37.8 | 2 24:-75.7 48:-70.5 72:-66.7 96:-65.0 112:-62.2 127:-58.2 | 3 24:-64.8 72:-60.9 96:-59.0 127:-55.6 | 5 24:-68.1 72:-63.6 96:-58.7 127:-55.1 | 6 24:-50.5 48:-48.5 72:-45.8 112:-43.8 127:-40.8 | 7 24:-51.2 48:-49.3 72:-47.9 112:-46.4 127:-43.7 | 8 24:-55.0 48:-52.6 72:-48.6 112:-47.6 127:-46.4",
        "kit-brushes": "0 60:-61.7 104:-30.8 127:-23.8 | 1 60:-46.8 104:-36.8 127:-20.3 | 2 60:-62.4 104:-44.9 127:-35.9 | 3 60:-67.3 104:-36.9 127:-26.4 | 5 60:-52.5 104:-40.5 127:-19.5 | 6 60:-55.8 104:-37.0 127:-31.3 | 7 60:-54.3 104:-41.2 127:-32.0 | 8 60:-49.7 104:-39.9 127:-35.0 | 9 60:-51.6 104:-38.4 127:-34.8 | 10 60:-49.5 104:-41.7 127:-30.7 | 12 60:-60.7 104:-46.8 127:-41.8 | 15 127:-30.6",
        "kit-brushes+": "0 16:-65.0 32:-48.5 48:-43.5 64:-41.2 80:-39.4 96:-36.9 112:-35.1 127:-33.8 | 1 16:-55.9 32:-51.8 48:-49.8 64:-46.7 80:-43.2 96:-38.0 112:-32.9 127:-28.3 | 2 16:-71.6 32:-63.2 48:-57.2 64:-55.8 80:-54.1 96:-51.2 112:-49.6 127:-46.9 | 3 16:-75.1 32:-62.3 48:-55.4 64:-52.6 80:-45.8 96:-42.5 112:-40.2 127:-36.3 | 5 16:-60.9 32:-56.4 48:-52.7 64:-49.5 80:-44.6 96:-39.0 112:-33.1 127:-28.6 | 6 16:-64.7 32:-56.5 48:-50.7 64:-47.9 80:-46.2 96:-44.0 112:-42.7 127:-40.9 | 7 16:-63.1 32:-60.4 48:-55.5 64:-50.3 80:-49.6 96:-45.4 112:-43.4 127:-42.5 | 8 16:-59.2 32:-57.2 48:-55.4 64:-51.1 80:-48.9 96:-48.0 112:-46.6 127:-44.7 | 9 16:-60.9 32:-56.4 48:-53.0 64:-50.7 80:-47.7 96:-45.0 112:-44.7 127:-44.5 | 10 16:-59.0 32:-55.9 48:-54.6 64:-50.9 80:-48.8 96:-45.2 112:-41.6 127:-39.5 | 12 16:-69.7 32:-64.5 48:-61.8 64:-58.4 80:-56.1 96:-54.6 112:-52.4 127:-51.9 | 15 127:-37.8",
        "kit-hand-percussion": "0 88:-50.6 127:-36.2 | 1 88:-45.6 127:-32.7 | 2 127:-52.4 | 3 88:-48.1 127:-38.6 | 4 127:-25.6 | 5 127:-33.7 | 6 88:-52.6 127:-30.8 | 7 88:-60.2 127:-39.3 | 8 88:-56.3 127:-36.0 | 9 127:-63.7 | 10 88:-56.4 127:-47.5 | 11 127:-58.2 | 12 88:-47.1 127:-38.6 | 13 88:-55.4 127:-45.4 | 14 127:-37.4 | 15 127:-48.8",
        "kit-hand-percussion+": "0 60:-53.5 104:-43.2 127:-39.0 | 1 60:-48.4 104:-35.5 | 2 60:-54.5 | 3 60:-50.5 104:-40.5 | 4 60:-28.1 | 5 60:-36.5 | 6 60:-55.4 104:-42.9 127:-33.7 | 7 60:-63.0 104:-42.1 | 8 60:-59.2 104:-50.6 127:-38.8 | 9 60:-66.2 | 10 60:-64.4 104:-53.9 127:-46.6 | 11 60:-61.0 | 12 60:-52.8 104:-47.1 127:-35.9 | 13 60:-64.3 104:-52.1 127:-44.4 | 14 60:-40.1 | 15 60:-50.3",
        "kit-cajon": "0 88:-46.9 127:-31.6 | 1 88:-53.0 127:-36.9 | 2 88:-51.5 127:-34.7 | 4 88:-62.0 127:-42.5 | 5 88:-57.6 127:-40.4 | 6 88:-42.6 127:-31.2 | 11 88:-58.9 127:-49.4 | 14 127:-67.4",
        "kit-cajon+": "0 40:-46.2 72:-40.1 104:-33.0 127:-30.5 | 1 40:-51.9 72:-46.8 104:-41.1 127:-35.1 | 2 40:-49.9 72:-41.7 104:-36.3 127:-32.9 | 4 40:-60.8 104:-48.6 127:-41.1 | 5 40:-57.2 72:-50.0 104:-44.5 127:-40.4 | 6 40:-40.8 72:-36.6 104:-32.3 127:-29.8 | 11 40:-53.9 72:-43.9 | 14 40:-61.5",
        "kit-african": "0 88:-42.0 127:-31.3 | 1 88:-47.8 127:-35.0 | 6 88:-42.8 127:-32.5 | 7 88:-43.4 127:-33.4 | 8 88:-43.8 127:-34.1 | 9 88:-56.7 127:-34.1 | 10 88:-49.6 127:-31.9 | 15 88:-44.0 127:-36.4",
        "kit-african+": "0 16:-36.3 32:-29.4 | 1 16:-42.8 32:-34.5 | 6 16:-35.4 32:-29.3 | 7 16:-38.7 32:-31.2 | 8 16:-38.8 32:-32.3 | 9 16:-50.4 32:-44.1 48:-39.3 64:-36.6 80:-33.8 96:-32.4 112:-30.1 127:-28.7 | 10 16:-43.6 32:-41.6 48:-39.7 64:-35.0 80:-32.9 96:-31.6 112:-29.5 127:-26.4 | 15 16:-40.8 32:-34.7",
        "kit-frame-drums": "0 88:-41.8 127:-30.0 | 1 88:-58.8 127:-50.5 | 2 127:-64.0 | 3 127:-66.9 | 4 127:-37.2 | 5 88:-52.7 127:-43.5 | 6 88:-58.7 127:-42.7 | 7 88:-65.7 127:-53.7 | 8 88:-62.2 127:-47.2 | 9 88:-60.3 127:-49.4 | 10 127:-62.5 | 11 88:-59.7 127:-50.1 | 12 88:-72.6 127:-55.7 | 13 88:-60.7 127:-57.4 | 14 127:-68.2 | 15 127:-57.3",
        "kit-frame-drums+": "0 60:-44.9 104:-33.1 | 1 60:-61.9 104:-53.7 | 2 60:-66.5 | 3 60:-70.0 | 4 60:-40.0 | 5 60:-55.9 104:-46.7 | 6 60:-61.9 104:-45.8 | 7 60:-68.9 104:-56.8 | 8 60:-65.4 104:-50.3 | 9 60:-70.2 104:-56.2 127:-48.1 | 10 60:-65.1 | 11 60:-62.4 104:-52.4 | 12 60:-75.7 104:-58.9 | 13 60:-63.9 104:-60.5 | 14 60:-70.1 | 15 60:-59.8",
        "kit-tabla": "0 127:-32.0 | 1 127:-35.2 | 2 127:-39.3 | 3 127:-31.7 | 4 127:-31.4 | 5 127:-43.8 | 6 127:-32.0 | 7 127:-32.3 | 8 127:-38.0 | 9 127:-31.4 | 10 127:-39.5 | 11 127:-40.1 | 12 127:-38.0 | 13 127:-34.6 | 14 127:-41.2 | 15 127:-36.5",
        "kit-tabla+": "0 127:-32.0 | 1 127:-35.8 | 2 127:-39.3 | 3 127:-31.7 | 4 127:-31.4 | 5 127:-43.0 | 6 127:-32.0 | 7 127:-32.3 | 8 127:-38.1 | 9 127:-31.4 | 10 127:-39.4 | 11 127:-40.0 | 12 127:-38.1 | 13 127:-34.7 | 14 127:-41.1 | 15 127:-36.2",
        "kit-guitar-body": "0 60:-40.5 104:-32.4 127:-27.5 | 1 60:-37.1 104:-33.7 127:-31.1 | 2 127:-50.1 | 3 127:-37.1 | 4 60:-37.1 104:-33.7 127:-31.1 | 5 60:-50.1 104:-41.9 127:-40.0 | 6 60:-51.3 104:-46.8 127:-41.5 | 7 60:-51.4 104:-46.8 127:-41.5 | 8 60:-51.3 104:-46.8 127:-41.5 | 9 60:-37.1 104:-33.7 127:-31.1 | 10 127:-50.1 | 11 127:-37.1 | 12 60:-50.1 104:-41.9 127:-40.1 | 13 60:-50.1 104:-41.9 127:-40.1 | 14 127:-50.1 | 15 60:-51.4 104:-46.8 127:-41.5",
        "kit-guitar-body+": "0 60:-42.2 104:-34.5 127:-29.3 | 1 60:-39.6 104:-37.4 127:-34.4 | 2 60:-52.7 | 3 60:-39.5 | 4 60:-39.5 104:-37.4 127:-34.4 | 5 60:-52.7 104:-45.2 127:-41.3 | 6 60:-53.7 104:-48.0 127:-42.9 | 7 60:-53.6 104:-48.1 127:-42.9 | 8 60:-53.6 104:-48.0 127:-42.9 | 9 60:-39.5 104:-37.4 127:-34.4 | 10 60:-52.7 | 11 60:-39.6 | 12 60:-52.7 104:-45.2 127:-41.3 | 13 60:-52.7 104:-45.2 127:-41.3 | 14 60:-52.7 | 15 60:-53.6 104:-48.1 127:-42.9",
    ]

    private static let all: [String: KitLoudness] = {
        let tables = measured.mapValues { text in
            var layers: [Int: [(top: Int, level: Double)]] = [:]
            for row in text.components(separatedBy: " | ") {
                let parts = row.split(separator: " ")
                guard let pad = parts.first.flatMap({ Int($0) }) else { continue }
                layers[pad] = parts.dropFirst().compactMap { part in
                    let pair = part.split(separator: ":")
                    guard pair.count == 2, let top = Int(pair[0]), let level = Double(pair[1]) else { return nil }
                    return (top, level)
                }
            }
            return layers
        }
        return Dictionary(uniqueKeysWithValues: tables.keys.filter { !$0.hasSuffix("+") }.map { ($0, KitLoudness([tables[$0], tables[$0 + "+"]].compactMap { $0 })) })
    }()
}

// MARK: - The hands

/// Where a kit's quiet strokes are played.
struct GhostHands: Sendable {
    /// The pads of the light strokes and how often each hand uses them.
    var pads: [(pad: Int, weight: Double)]
    /// The low drums: louder than the strokes a ghost is measured against.
    var low: Set<Int> = [0]
    /// Pads that ring by themselves beside the hands: a shaker, jingles.
    var time: Set<Int> = [14]

    /// The hands on a kit whose bars play `pads`; nil for a kit played with sticks. A player's hands stay on the drums that play: under a
    /// handpan no slap joins a beat that has none.
    static func on(_ kit: String?, playing pads: Set<Int>) -> GhostHands? {
        guard let kit, !RecordedKits.isPlayedWithSticks(.kit(kit)) else { return nil }
        func hands(_ all: [(pad: Int, weight: Double)], low: Set<Int>, time: Set<Int>, else quiet: [(pad: Int, weight: Double)]) -> GhostHands {
            let playing = all.filter { pads.contains($0.pad) }
            return GhostHands(pads: playing.isEmpty ? quiet : playing, low: low, time: time)
        }
        switch kit {
        case "kit-cajon":
            // The finger tips beside the slap, now and then the edge.
            return hands([(2, 0.8), (5, 0.2)], low: [0, 6], time: [11, 14], else: [(2, 1)])
        case "kit-hand-percussion":
            // Heel and tip on the conga, or the bongos where they lead; the palm on the low drum when nothing else plays.
            guard !pads.isDisjoint(with: [0, 1, 6, 7, 8]) else { return GhostHands(pads: [(14, 1)], low: [], time: []) }
            return hands([(1, 0.6), (6, 0.4), (8, 0.35), (7, 0.25)], low: [0], time: [2, 3, 10, 11, 12, 13, 14], else: [(0, 1)])
        case "kit-african":
            return hands([(8, 0.6), (15, 0.4)], low: [0], time: [2, 14], else: [(8, 1)])
        case HandDrums.kitID:
            // "Tek" and "ka" of the fingers on a goblet drum; the muted skin of a frame drum. Jingles whisper along where they play.
            return hands([(5, 0.6), (13, 0.4), (8, 0.5), (12, 0.4), (15, 0.2)], low: [0, 4, 6], time: [11, 14], else: [(5, 1)])
        case HandDrums.tablaID:
            // Te and Ti of the right hand, Ka of the left.
            return hands([(10, 0.45), (5, 0.3), (2, 0.25)], low: [0, 3, 6, 9], time: [], else: [(10, 0.6), (5, 0.4)])
        case "kit-guitar-body":
            return GhostHands(pads: [(2, 0.6), (6, 0.4)], low: [0], time: [])
        default: return nil
        }
    }
}

// MARK: - Playing

/// Plays the compiled strokes with the song's touch.
enum DrumTouchPlayer {
    static let step = barTicks / 16
    /// A song never compiles to more notes than it may hold.
    private static let budget = 30_000

    static func apply(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        guard let touch = project.drumTouch, !touch.isNeutral, !notes.isEmpty else { return notes }
        let drums = project.tracks.firstIndex { $0.role == .drums } ?? -1
        var result = notes
        let grooves = Grooves(notes, drums: drums, project: project)
        if let amount = touch.ghosts { result = Ghosts(project, drums: drums, grooves: grooves).play(result, amount: amount) }
        if let ratio = touch.swing { swing(&result, to: ratio, drums: drums, grooves: grooves, project: project) }
        if let offset = touch.snareOffset, offset != 0 { move(&result, by: offset, drums: drums, project: project) }
        return result
    }

    /// Nothing the snare or the swing moved ahead of the loop's start is lost: it plays on it. One that belongs to the bar after the loop's `end`
    /// is not heard in the loop.
    static func hold(_ notes: [CompiledNote], from floor: Int, until end: Int = .max) -> [CompiledNote] {
        func isNext(_ note: CompiledNote) -> Bool { note.nudge < 0 && note.tick < end && note.tick - note.nudge >= end }
        let notes = notes.contains(where: isNext) ? notes.filter { !isNext($0) } : notes
        guard floor > 0, notes.contains(where: { $0.nudge < 0 && $0.tick < floor && $0.tick - $0.nudge >= floor }) else { return notes }
        var held = notes
        for index in held.indices where held[index].nudge < 0 && held[index].tick < floor && held[index].tick - held[index].nudge >= floor {
            held[index].nudge += floor - held[index].tick
            held[index].tick = floor
        }
        return sorted(held)
    }

    /// In the order of `Compiler.notes`.
    private static func sorted(_ notes: [CompiledNote]) -> [CompiledNote] {
        let order = notes.indices.sorted { (a: Int, b: Int) -> Bool in
            if notes[a].tick != notes[b].tick { return notes[a].tick < notes[b].tick }
            return notes[a].pitch != notes[b].pitch ? notes[a].pitch < notes[b].pitch : a < b
        }
        return order.map { notes[$0] }
    }

    // MARK: Swing

    /// One ratio for every drum, the ghosts, the hats and the band. The written swing is measured first, so nothing is swung twice and a
    /// drummer keeps his spread.
    private static func swing(_ notes: inout [CompiledNote], to ratio: Double, drums: Int, grooves: Grooves, project: Project) {
        let click = project.tracks.firstIndex { $0.id == ClickTrack.id }
        var lines: [Int: [Int: Double]] = [:]
        for index in project.tracks.indices where project.tracks[index].role == .melody && index != click && project.tracks[index].name != GuitarPhrases.trackName {
            lines[index] = grooves.lines(notes, track: index)
        }
        for index in notes.indices {
            let note = notes[index], track = note.track
            guard track != click, project.tracks.indices.contains(track), let section = grooves.section(at: note.tick) else { continue }
            let span = grooves.triplet[section] ? ppq : ppq / 2, start: Int, end: Int
            if track == drums {
                start = warp(note.tick, span: span, from: grooves.place(note.tick, section: section), to: ratio)
                end = start + note.duration
            } else if project.tracks[track].role == .melody {
                // A line on the grid goes with the drummer; a line played freely keeps its own time.
                guard let from = lines[track]?[section] else { continue }
                let off = Int(((ratio - from) * Double(span)).rounded())
                func moved(_ tick: Int) -> Int { abs(tick % span - Int(from * Double(span))) <= 40 ? tick + off : tick }
                start = moved(note.tick); end = max(start + 1, moved(note.tick + note.duration))
            } else {
                let from = grooves.triplet[section] ? project.sections[section].backing?.swing ?? 0.5 : 0.5
                start = warp(note.tick, span: span, from: from, to: ratio)
                end = max(start + 1, warp(note.tick + note.duration, span: span, from: from, to: ratio))
            }
            notes[index].tick = start; notes[index].duration = end - start; notes[index].nudge += start - note.tick
        }
    }

    /// Chords as the band plays them with the song's swing (`swing`).
    static func swung(_ chords: [ChordEvent], in project: Project) -> [ChordEvent] {
        guard let ratio = project.drumTouch?.swing else { return chords }
        let grooves = Grooves(Compiler.written(project), drums: project.tracks.firstIndex { $0.role == .drums } ?? -1, project: project)
        return chords.map { chord in
            guard let section = grooves.section(at: chord.tick) else { return chord }
            let span = grooves.triplet[section] ? ppq : ppq / 2, from = grooves.triplet[section] ? project.sections[section].backing?.swing ?? 0.5 : 0.5
            var moved = chord
            moved.tick = warp(chord.tick, span: span, from: from, to: ratio)
            moved.duration = max(1, warp(chord.tick + chord.duration, span: span, from: from, to: ratio) - moved.tick)
            return moved
        }
    }

    /// `tick` with the middle of its `span` moved from one place to another; both ends of the span stay.
    static func warp(_ tick: Int, span: Int, from: Double, to: Double) -> Int {
        guard abs(from - to) > 0.002, (0.3...0.8).contains(from) else { return tick }
        let place = Double(tick % span) / Double(span), start = tick - tick % span
        let moved = place <= from ? place * to / from : to + (place - from) * (1 - to) / (1 - from)
        return start + Int((moved * Double(span)).rounded())
    }

    // MARK: The snare

    /// The snare a little ahead of the beat or behind it, the same milliseconds at every tempo. A clap, a rim or the slap of a hand drum moves
    /// where it plays the back beat.
    private static func move(_ notes: inout [CompiledNote], by milliseconds: Double, drums: Int, project: Project) {
        let ticks = Int((milliseconds * PlaybackFeel.ticks(perMillisecond: project.bpm)).rounded())
        guard ticks != 0 else { return }
        let kit = HandDrums.kit(of: project), sticks = RecordedKits.isPlayedWithSticks(kit.map(RecordedKits.Wish.kit))
        let starts = project.sections.map(\.start).sorted(), length = project.length
        for index in notes.indices where notes[index].track == drums && [1, 4, 5].contains(notes[index].pad) {
            let note = notes[index], base = note.tick - note.nudge, slot = (base + step / 4) / step % 16
            guard sticks && note.pad == 1 || !note.isGhost && (slot == 4 || slot == 12) else { continue }
            let floor = starts.last { $0 <= base } ?? 0
            let tick = min(length - 1, max(floor, note.tick + ticks))
            notes[index].tick = tick; notes[index].nudge += tick - note.tick
        }
    }

    // MARK: The groove that is there

    /// How each part's drums stand now: in pairs or in triplets, and where the second of a pair falls.
    struct Grooves {
        let sections: [Section]
        private let order: [Int]
        /// By section: the beat divides in three.
        private(set) var triplet: [Bool] = []
        private var places: [Double] = []
        private var bars: [Int: Double] = [:]

        init(_ notes: [CompiledNote], drums: Int, project: Project) {
            sections = project.sections
            order = sections.indices.sorted { project.sections[$0].start < project.sections[$1].start }
            triplet = Array(repeating: false, count: sections.count)
            places = Array(repeating: 0.5, count: sections.count)
            var strokes: [[Int]] = Array(repeating: [], count: sections.count), song: (off: [Int], count: Int) = ([], 0)
            var found: [(place: Double?, bars: [Int: [Int]])] = []
            for note in notes where note.track == drums && note.pad >= 0 {
                if let section = section(at: note.tick) { strokes[section].append(note.tick) }
            }
            for section in sections.indices {
                // The last of three falls at 640, the middle of a straight beat at 480.
                var late = 0, middle = 0
                for tick in strokes[section] {
                    let place = tick % ppq
                    if (580...690).contains(place) { late += 1 } else if (430...540).contains(place) { middle += 1 }
                }
                triplet[section] = late > middle || (late == middle && sections[section].backing?.swing != nil)
                let span = triplet[section] ? ppq : ppq / 2
                var all: [Int] = [], byBar: [Int: [Int]] = [:]
                for tick in strokes[section] {
                    let place = tick % span
                    guard place * 100 > span * 42, place * 100 < span * 77 else { continue }
                    all.append(place); byBar[tick / barTicks, default: []].append(place)
                }
                found.append((Self.settled(all, of: strokes[section].count, span: span), byBar))
                if !triplet[section] { song.off += all; song.count += strokes[section].count }
            }
            // A part that does not tell goes with the drummer's other parts where they swing, else it is straight.
            let usual = Self.settled(song.off, of: song.count, span: ppq / 2).flatMap { $0 >= 0.58 ? $0 : nil } ?? 0.5
            for section in sections.indices {
                let place = found[section].place ?? (triplet[section] ? sections[section].backing?.swing ?? 0.64 : usual)
                places[section] = place
                // A drummer drifts a little from bar to bar; a turn in triplets is no drift.
                for (bar, own) in found[section].bars where own.count >= 3 {
                    let here = Double(own.sorted()[own.count / 2]) / Double(triplet[section] ? ppq : ppq / 2)
                    if abs(here - place) <= 0.05 { bars[bar] = here }
                }
            }
        }

        /// Where the second of a pair falls, told by the strokes that stand there (`off`, in ticks of the pair's `span`) among `count`. Nil where
        /// they are few or do not agree: a flam, a pick-up or a fill is no swing.
        static func settled(_ off: [Int], of count: Int, span: Int) -> Double? {
            guard off.count >= 4, off.count * 12 >= count else { return nil }
            let middle = off.sorted()[off.count / 2], near = off.filter { abs($0 - middle) * 100 <= span * 7 }.count
            return near * 2 > off.count ? Double(middle) / Double(span) : nil
        }

        func section(at tick: Int) -> Int? {
            var low = 0, high = order.count - 1
            guard high >= 0, tick >= sections[order[0]].start else { return nil }
            while low < high {
                let middle = (low + high + 1) / 2
                if sections[order[middle]].start <= tick { low = middle } else { high = middle - 1 }
            }
            let section = sections[order[low]]
            return tick < section.start + section.length ? order[low] : nil
        }

        /// Where the second of a pair falls around `tick`.
        func place(_ tick: Int, section: Int) -> Double { bars[tick / barTicks] ?? places[section] }

        /// Where a line's off notes fall by section; a section it plays freely in is missing.
        func lines(_ notes: [CompiledNote], track: Int) -> [Int: Double] {
            var ticks: [Int: [Int]] = [:], result: [Int: Double] = [:]
            for note in notes where note.track == track { if let section = section(at: note.tick) { ticks[section, default: []].append(note.tick) } }
            for (section, all) in ticks {
                let span = triplet[section] ? ppq : ppq / 2
                let off = all.map { $0 % span }.filter { $0 * 100 > span * 42 && $0 * 100 < span * 77 }.sorted()
                let from = off.isEmpty ? (triplet[section] ? sections[section].backing?.swing ?? 0.5 : 0.5) : Double(off[off.count / 2]) / Double(span)
                let near = all.filter { tick in
                    let place = tick % span
                    return place <= 40 || place >= span - 40 || abs(place - Int(from * Double(span))) <= 40
                }
                if near.count * 10 >= all.count * 7 { result[section] = from }
            }
            return result
        }
    }

    // MARK: Ghost strokes

    private struct Ghosts {
        let project: Project, drums: Int, grooves: Grooves
        let kit: String?, loudness: KitLoudness, dice: FeelDice
        /// Where nothing is added: fills and stops, and strokes the musician played or programmed (unless the musician asked for ghosts).
        let closed: [Range<Int>], own: [Range<Int>]
        /// The musician's own strokes, which "none" leaves as well.
        let programmed: [Range<Int>]

        init(_ project: Project, drums: Int, grooves: Grooves) {
            self.project = project; self.drums = drums; self.grooves = grooves
            kit = HandDrums.kit(of: project)
            loudness = KitLoudness.of(kit)
            // The same kit gives the same hands: a song opened from a link or a room plays its ghosts as it did.
            var seed: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in (kit ?? "kit").utf8 { seed = (seed ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
            dice = FeelDice(base: seed)
            closed = project.sections.compactMap { section in
                guard let transition = section.transition, transition.fill != nil || transition.stop != nil else { return nil }
                let end = section.start + section.length
                return max(section.start, end - transition.window * ppq)..<end
            }
            let theirs = drums >= 0 ? AppMusic.programmedBeats(project) : []
            programmed = theirs.isEmpty ? [] : project.tracks[drums].clips.filter { $0.muted != true && theirs.contains($0.patternID) }.map { $0.start..<($0.start + $0.length) }
            own = AppMusic.choseGhosts(project) ? programmed : []
        }

        private func isMuted(_ pad: Int) -> Bool { project.tracks[drums].isPadMuted(pad) }
        private func isOwn(_ tick: Int) -> Bool { own.contains { $0.contains(tick) } }

        /// What the ghosts of a part are measured against.
        private struct Accents { var levels: [Double], velocity: Int }

        /// The velocity a main stroke is heard at: the feel and the phrase dynamics lean on the back beat and take the other snares down
        /// (`PlaybackFeel`, `PhraseDynamics`); ghosts are left as they are placed.
        private func heard(_ note: CompiledNote, hands: Bool, feel: Double) -> Int {
            guard feel > 0 else { return note.velocity }
            let slot = (note.tick + step / 4) / step % 16, velocity = Double(note.velocity), change: Double
            switch PlaybackFeel.role(of: note, track: .drums) {
            case .behind: change = hands ? 1 : slot == 4 || slot == 12 ? 6 : -0.38 * velocity * min(1, feel) - 2
            case .hat: change = slot % 4 == 0 ? 4 : slot % 2 == 0 ? -7 : -14
            default: change = 0
            }
            return min(127, max(1, Int((velocity + change * (change < 0 && !hands ? 1 : feel)).rounded())))
        }

        /// The accents of `pads`. Where a part's strong strokes lie on both sides of a layer of the recording, the quieter of them count: a
        /// ghost stays under those too.
        private func accents(_ strokes: [CompiledNote], _ pads: (Int) -> Bool, hands: Bool, feel: Double) -> Accents? {
            let hits = strokes.filter { pads($0.pad) }
            guard !hits.isEmpty else { return nil }
            let levels = hits.map { loudness.level($0.pad, heard($0, hands: hands, feel: feel)) }, velocities = hits.map(\.velocity).sorted()
            return Accents(levels: loudness.levels.indices.map { table in
                let all = levels.map { $0[table] }.sorted(), strong = all.filter { $0 >= all[all.count * 9 / 10] - 9 }
                return strong[strong.count / 2]
            }, velocity: velocities[velocities.count * 4 / 5])
        }

        /// The back beat of a drummer with sticks, the quieter of its strokes: a few hard hits do not lift the ghosts to the others. A half-time beat
        /// has it on three; where no beat holds it, the strong snares count.
        private func backbeat(_ strokes: [CompiledNote], feel: Double) -> Accents? {
            let snares = strokes.filter { $0.pad == 1 }, bars = Set(strokes.map { ($0.tick + step / 4) / barTicks }).count
            guard !snares.isEmpty else { return nil }
            let top = snares.map(\.velocity).sorted()[snares.count * 4 / 5]
            func on(_ slots: [Int]) -> [CompiledNote]? {
                let hits = snares.filter { slots.contains(($0.tick + step / 4) / step % 16) && $0.velocity * 10 >= top * 6 }
                return hits.count * 2 >= bars ? hits : nil
            }
            let main = on([4, 12]) ?? on([8]) ?? snares.filter { $0.velocity * 10 >= top * 7 }
            let levels = main.map { loudness.level(1, heard($0, hands: false, feel: feel)) }
            return Accents(levels: loudness.levels.indices.map { table in levels.map { $0[table] }.sorted()[levels.count / 4] }, velocity: main.map(\.velocity).sorted()[main.count / 2])
        }

        /// The usual stroke of the hat: neither its few hard ones nor the soft ones between them.
        private func time(_ strokes: [CompiledNote], feel: Double) -> Accents? {
            let hits = strokes.filter { $0.pad == 2 || $0.pad == 14 }
            guard !hits.isEmpty else { return nil }
            let levels = hits.map { loudness.level($0.pad, heard($0, hands: false, feel: feel)) }
            return Accents(levels: loudness.levels.indices.map { table in levels.map { $0[table] }.sorted()[levels.count * 2 / 3] }, velocity: hits.map(\.velocity).sorted()[hits.count / 2])
        }

        /// The back beat of a drummer with sticks; the slaps and open strokes of a hand drum, not its low ones, which are louder by themselves.
        private func accentsOfPart(_ strokes: [CompiledNote], hands: GhostHands?, feel: Double) -> Accents? {
            guard let hands else { return backbeat(strokes, feel: feel) }
            return accents(strokes, { !hands.low.contains($0) && !hands.time.contains($0) }, hands: true, feel: feel) ?? accents(strokes, { _ in true }, hands: true, feel: feel)
        }

        func play(_ notes: [CompiledNote], amount: Double) -> [CompiledNote] {
            guard drums >= 0 else { return notes }
            var parts: [[Int]] = Array(repeating: [], count: project.sections.count)
            for index in notes.indices where notes[index].track == drums && notes[index].pad >= 0 {
                if let section = grooves.section(at: notes[index].tick + step / 4) { parts[section].append(index) }
            }
            let onsets: [Int] = notes.filter { $0.track == drums && $0.pad >= 0 }.map { $0.tick }.sorted()
            var result = notes, added: [CompiledNote] = [], silent = Set<Int>()
            for (section, indices) in parts.enumerated() where !indices.isEmpty {
                let strokes: [CompiledNote] = indices.map { notes[$0] }.sorted { (a: CompiledNote, b: CompiledNote) -> Bool in a.tick == b.tick ? a.pad < b.pad : a.tick < b.tick }
                let feel = PhraseDynamics.depth(project.resolvedFeel(for: project.sections[section]))
                let hands = GhostHands.on(kit, playing: Set(strokes.map(\.pad)))
                let main = accentsOfPart(strokes, hands: hands, feel: feel)
                // "None": the taps a recorded drummer played between his back beats rest too, the last of them to go. A hand drum's light strokes
                // are its rhythm, and the strokes the musician programmed are the musician's: both stay.
                if hands == nil, amount < Self.few, let main {
                    silent.formUnion(indices.filter { index in
                        isSoft(notes[index], under: main) && !programmed.contains { $0.contains(notes[index].tick) } && dice.unit(tick: notes[index].tick, pitch: 6, salt: 37) * Self.few >= amount
                    })
                }
                guard amount > 0 else { continue }
                if hands == nil, let main {
                    // The drummer's own ghosts were recorded for a kit with many soft layers; on this one they come up to where they are heard.
                    for index in indices where notes[index].pad == 1 && !isOwn(notes[index].tick) && loudness.depth(1, notes[index].velocity, under: main.levels) > 22 {
                        let depth = 15 + 5 * max(0, 1 - Double(notes[index].velocity) / 45)
                        guard let velocity = place(1, depth: depth, under: main)?.velocity else { continue }
                        result[index].velocity = max(notes[index].velocity, velocity); result[index].fileVelocity = notes[index].velocity; result[index].isGhost = true
                    }
                }
                if let hands {
                    added += net(strokes, hands: hands, main: main, section: section, amount: amount, onsets: onsets)
                } else {
                    added += sticks(strokes, main: main, hats: time(strokes, feel: feel), section: section, amount: amount, onsets: onsets)
                }
                if notes.count + added.count > DrumTouchPlayer.budget { return notes }
            }
            if !silent.isEmpty { result = result.indices.filter { !silent.contains($0) }.map { result[$0] } }
            return result + added
        }

        /// Under this amount the drummer's own taps thin out as well.
        private static let few = 0.15

        /// A ghost the pattern itself holds: a tap on the snare well under the back beat and off it.
        private func isSoft(_ note: CompiledNote, under main: Accents) -> Bool {
            let slot = (note.tick + step / 4) / step % 16
            return note.pad == 1 && slot % 4 != 0 && note.velocity * 10 < main.velocity * 7 && loudness.depth(1, note.velocity, under: main.levels) >= 8
        }

        /// The velocity `depth` dB under the accents.
        private func place(_ pad: Int, depth: Double, under main: Accents, least: Double = 9) -> (velocity: Int, miss: Double)? {
            loudness.place(pad, depth: depth, under: main.levels, least: least, atMost: main.velocity * 17 / 20)
        }

        /// The places of a bar: sixteenths, or thirds of the beat, each where this bar's own off strokes fall.
        private func places(_ bar: Int, section: Int) -> [(tick: Int, slot: Int)] {
            let start = bar * barTicks, place = grooves.place(start, section: section)
            if grooves.triplet[section] {
                return (0..<12).map { n in
                    let beat = start + n / 3 * ppq
                    return (beat + [0, Int(place * 480), Int(place * 960)][n % 3], [0, 1, 3][n % 3] + n / 3 * 4)
                }
            }
            return (0..<16).map { (start + $0 / 2 * 480 + ($0 % 2 == 1 ? Int(place * 480) : 0), $0) }
        }

        /// Whether the drums are playing around `tick`: not before they enter, after they stop, in a rest, a fill or somebody's own part.
        private func isOpen(_ tick: Int, _ onsets: [Int]) -> Bool {
            var low = 0, high = onsets.count
            while low < high { let middle = (low + high) / 2; if onsets[middle] <= tick + 60 { low = middle + 1 } else { high = middle } }
            guard low > 0, low < onsets.count, onsets[low] - onsets[low - 1] < 9 * step else { return false }
            return !closed.contains { $0.contains(tick) } && !isOwn(tick)
        }

        /// How a hand leans on a stroke, in dB under the accents: softer after an accent, firmer into one, the hands a little apart, and the
        /// phrase opening towards its end.
        private func depth(_ tick: Int, slot: Int, afterAccent: Bool, beforeAccent: Bool, amount: Double, energy: SectionEnergy, bar: Int) -> Double {
            var depth = 11 + (1 - amount) * 2
            if afterAccent { depth += 3 } else if beforeAccent { depth -= 2.5 }
            depth += slot % 2 == 1 ? 0.8 : -0.8
            depth += [1.2, 0.3, -0.3, -1.2][bar % 4] - Double(slot) / 15
            depth += energy == .calm ? 2 : energy == .dense ? -1 : 0
            depth += dice.signed(tick: tick, pitch: slot, salt: 41) * 1.5
            return min(18, max(9, depth))
        }

        private func energy(_ section: Int) -> SectionEnergy { project.sections[section].backing?.resolvedEnergy ?? .normal }

        /// A calm part has fewer ghosts, a full one more.
        private func share(_ amount: Double, _ energy: SectionEnergy) -> Double { min(1, amount * (energy == .calm ? 0.75 : energy == .dense ? 1.15 : 1)) }

        private func ghost(_ tick: Int, _ pad: Int, _ velocity: Int, depth: Double, under main: Accents) -> CompiledNote {
            // Many places end at the edge of a recorded layer. No hand strikes twice the same, and none falls into the layer below.
            let less = Int(Double(velocity) * 0.1 * dice.unit(tick: tick, pitch: pad, salt: 36)), here = loudness.level(pad, velocity)
            let stays = zip(here, loudness.level(pad, velocity - less)).allSatisfy { $0 - $1 < 2.5 }
            let velocity = stays ? velocity - less : zip(here, loudness.level(pad, velocity + less)).allSatisfy { $1 - $0 < 2.5 } ? velocity + less : velocity
            return CompiledNote(tick: tick, duration: 120, pitch: Compiler.drumMap[pad], velocity: velocity, track: drums, pad: pad, instrument: 1, isGhost: true,
                                // Another kit has other layers: there a ghost is as much softer than the accents as most drums play it.
                                fileVelocity: min(velocity, max(12, Int(Double(main.velocity) * pow(10, -depth / 40)))))
        }

        /// The net of a hand drum: the hands go on between the strokes and only get quieter.
        private func net(_ strokes: [CompiledNote], hands: GhostHands, main: Accents?, section: Int, amount: Double, onsets: [Int]) -> [CompiledNote] {
            guard let main else { return [] }
            let energy = energy(section), share = share(amount, energy), first = project.sections[section].start
            let played = strokes.filter { !hands.time.contains($0.pad) }, beside = strokes.filter { hands.time.contains($0.pad) }
            let pads = hands.pads.filter { !isMuted($0.pad) }
            guard !pads.isEmpty else { return [] }
            let line = played.isEmpty ? strokes : played, ticks = line.map(\.tick)
            var result: [CompiledNote] = [], next = 0, near = 0
            for bar in first / barTicks..<(first + project.sections[section].length) / barTicks {
                for (tick, slot) in places(bar, section: section) {
                    while next < ticks.count, ticks[next] < tick { next += 1 }
                    if next < ticks.count, ticks[next] - tick < 130 { continue }
                    if next > 0, tick - ticks[next - 1] < 130 { continue }
                    // The eighths go on longest; in a calm part the hand lets some sixteenths go, and a shaker alone has no other hand.
                    let chance = min(1, share * 1.25) * (slot % 2 == 0 ? 1 : energy == .calm ? 0.7 : 0.95) * (pads[0].pad == 14 ? 0.6 : 1)
                    guard dice.unit(tick: tick, pitch: 1, salt: 31) < chance, isOpen(tick, onsets) else { continue }
                    let before = next > 0 && tick - ticks[next - 1] < 300 && isAccent(line[next - 1], main)
                    let after = next < ticks.count && ticks[next] - tick < 300 && isAccent(line[next], main)
                    let depth = depth(tick, slot: slot, afterAccent: before, beforeAccent: after, amount: amount, energy: energy, bar: bar)
                    guard let stroke = finger(pads, tick: tick, slot: slot, depth: depth, under: main) else { continue }
                    // A shaker or jingles in the same place: the stroke lands with them.
                    while near < beside.count, beside[near].tick < tick - 60 { near += 1 }
                    let late = Int((3 + dice.signed(tick: tick, pitch: 2, salt: 32) * 7).rounded())
                    let at = near < beside.count && beside[near].tick <= tick + 60 ? beside[near].tick : max(first, tick + late)
                    result.append(ghost(at, stroke.pad, stroke.velocity, depth: depth, under: main))
                }
            }
            return result
        }

        private func isAccent(_ note: CompiledNote, _ main: Accents) -> Bool { loudness.depth(note.pad, note.velocity, under: main.levels) < 6 }

        /// The hand that is free takes the stroke; one whose recordings are too far from `depth` leaves it to the other.
        private func finger(_ pads: [(pad: Int, weight: Double)], tick: Int, slot: Int, depth: Double, under main: Accents) -> (pad: Int, velocity: Int)? {
            let weights = pads.enumerated().map { $0.element.weight * (($0.offset + slot) % 2 == 0 ? 1.5 : 0.6) }
            var pick = dice.unit(tick: tick, pitch: 3, salt: 33) * weights.reduce(0, +), first = 0
            for (index, weight) in weights.enumerated() { first = index; pick -= weight; if pick < 0 { break } }
            var best: (pad: Int, velocity: Int)?, distance = Double.infinity
            for index in [first] + pads.indices.filter({ $0 != first }) {
                guard let place = place(pads[index].pad, depth: depth, under: main) else { continue }
                if place.miss < 5 { return (pads[index].pad, place.velocity) }
                if place.miss < distance { best = (pads[index].pad, place.velocity); distance = place.miss }
            }
            return best
        }

        /// How readily a drummer's left hand taps the snare on each sixteenth: around the back beats, never on them.
        private static let snare: [Double] = [0, 0.55, 0.35, 0.5, 0, 0.45, 0.5, 0.95, 0.1, 0.9, 0.55, 0.5, 0, 0.4, 0.45, 0.8]

        /// A drummer with sticks: taps on the snare around the back beat, and the hat's hand going on between its strokes.
        private func sticks(_ strokes: [CompiledNote], main: Accents?, hats: Accents?, section: Int, amount: Double, onsets: [Int]) -> [CompiledNote] {
            let energy = energy(section), share = share(amount, energy), first = project.sections[section].start
            var bars: [Int: [CompiledNote]] = [:]
            for note in strokes { bars[(note.tick + step / 4) / barTicks, default: []].append(note) }
            var result: [CompiledNote] = []
            for bar in first / barTicks..<(first + project.sections[section].length) / barTicks {
                guard let mine = bars[bar] else { continue }
                let snares = mine.filter { $0.pad == 1 }, time = mine.filter { $0.pad == 2 || $0.pad == 14 }
                let taps = main.map { main in snares.contains { $0.velocity * 10 >= main.velocity * 7 } } == true && !isMuted(1)
                let written = main.map { main in snares.filter { $0.velocity * 10 < main.velocity * 7 }.count } ?? 0
                // A beat with toms, or one the snare fills, is a turn.
                let turns = Set((0..<4).filter { beat in
                    let inside = mine.filter { ($0.tick + step / 4) % barTicks / ppq == beat }
                    return inside.filter { (6...8).contains($0.pad) }.count >= 2 || inside.filter { $0.pad == 1 }.count >= 3
                })
                for (tick, slot) in places(bar, section: section) where !turns.contains(slot / 4) {
                    let here = mine.filter { abs($0.tick - tick) <= 90 }
                    let late = Int((2 + dice.signed(tick: tick, pitch: 2, salt: 32) * 6).rounded())
                    // A ghost lands with what plays in its place.
                    let at = here.min { abs($0.tick - tick) < abs($1.tick - tick) }?.tick ?? tick + late
                    if taps, let main, !snares.contains(where: { abs($0.tick - tick) < 150 }) {
                        var chance = share * Self.snare[slot] * max(0.25, 1 - Double(written) / 5)
                        if here.contains(where: { $0.pad == 0 }) { chance *= 0.35 }
                        if dice.unit(tick: tick, pitch: 4, salt: 34) < chance, isOpen(tick, onsets) {
                            let after = snares.contains { tick - $0.tick > 0 && tick - $0.tick < 300 }, before = snares.contains { $0.tick - tick > 0 && $0.tick - tick < 300 }
                            let depth = depth(tick, slot: slot, afterAccent: after, beforeAccent: before, amount: amount, energy: energy, bar: bar)
                            if let place = place(1, depth: depth, under: main) { result.append(ghost(at, 1, place.velocity, depth: depth, under: main)) }
                        }
                    }
                    // The hat between its eighths, never over an open one.
                    guard let hats, time.count >= 4, slot % 2 == 1, !grooves.triplet[section], !time.contains(where: { abs($0.tick - tick) < 150 }),
                          let last = time.last(where: { $0.tick < tick }), !isMuted(last.pad), !mine.contains(where: { $0.pad == 3 && $0.tick <= tick + 60 && tick - $0.tick < 2 * step + 60 }),
                          dice.unit(tick: tick, pitch: 5, salt: 35) < share * (slot % 4 == 3 ? 0.6 : 0.4), isOpen(tick, onsets) else { continue }
                    let depth = min(14, max(6, depth(tick, slot: slot, afterAccent: false, beforeAccent: slot % 4 == 3, amount: amount, energy: energy, bar: bar) - 5))
                    if let place = place(last.pad, depth: depth, under: hats, least: 6) { result.append(ghost(at, last.pad, place.velocity, depth: depth, under: hats)) }
                }
            }
            return result
        }
    }
}
