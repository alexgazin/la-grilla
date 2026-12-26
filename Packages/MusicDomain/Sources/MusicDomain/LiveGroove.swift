import Foundation

// MARK: - 67 · Drums played like a drummer

/// Andrey on build 65: "the beat still sounds like a programmed, neural-net grid, with no live
/// dynamics". A generated draft's drums stood on the sixteenths with the generator's velocities.
///
/// `table` holds how ten human drummers of the Groove MIDI Dataset (13.6 hours, CC BY 4.0) placed and
/// weighted their kick, snare, hats and ride on each sixteenth, per style: a funk drummer's ghost notes,
/// the jazz ride's swung eighths, the rock snare's backbeat sitting on the beat while the hats lean
/// ahead. `perform` plays a draft's programmed drums that way: each hit moves to where the drummers put
/// it (with a little of their spread, the same on every playback and export) and takes their accents.
/// Machine styles (house, techno, trap) stay on the grid: their drums are machines.
public enum LiveGroove {
    struct Cell: Sendable {
        let offset: Int, spread: Int, velocity: Int
        init(_ offset: Int, _ spread: Int, _ velocity: Int) { self.offset = offset; self.spread = spread; self.velocity = velocity }
    }

    /// The drummers' style for a draft: the band the words name, else its genre; nil keeps the grid.
    public static func style(words: String, genre: BeatPreset.Genre) -> String? {
        if let band = StyleBand.band(for: words).map({ StyleBand.drumAlias[$0.id] ?? $0.id }) {
            switch band {
            case "reggae": return "reggae"
            case "country", "folk", "celtic": return "country"
            case "blues", "gospel": return "soul"
            case "punk": return "punk"
            case "latin", "bossa", "tango", "flamenco": return "latin"
            case "funk": return "funk"
            case "jazz-trio", "big-band", "modern-jazz": return "jazz"
            case "rock-ballad", "indie", "ballad": return "pop"
            case "chillout": return "hiphop"
            case "edm": return nil
            default: break
            }
        }
        switch genre {
        case .boomBap, .lofi, .westCoast: return "hiphop"
        case .funk: return "funk"
        case .rock: return "rock"
        case .jazz: return "jazz"
        case .rnb: return "soul"
        case .pop: return "pop"
        case .afro: return "afrobeat"
        case .acoustic, .world: return "soul"
        case .trap, .drill, .phonk, .house, .techno, .garage, .dnb, .bass, .reggaeton, .jersey, .electro, .synthwave, .chiptune: return nil
        }
    }

    /// Which lane of the table plays a pad (`Compiler.padNames`); nil leaves the pad as written.
    static func lane(pad: Int) -> Int? {
        switch pad {
        case 0: 0              // kick
        case 1, 4, 5: 1        // snare, clap, rim
        case 2, 3, 11, 14: 2   // hats, tambourine, shaker
        case 10, 9: 3          // ride, crash
        default: nil
        }
    }

    /// Plays every drum pattern of the project's drum tracks the drummers' way.
    /// `only`: the patterns to play (a backing's new ones); nil plays every drum pattern.
    public static func perform(_ project: inout Project, style: String, seed: UInt64, only: Set<UUID>? = nil) {
        guard let lanes = table[style] else { return }
        let drumPatterns = Set(project.tracks.filter { $0.role == .drums }.flatMap { $0.clips.map(\.patternID) })
        let step = ppq / 4
        for index in project.patterns.indices where drumPatterns.contains(project.patterns[index].id) && only.map({ $0.contains(project.patterns[index].id) }) != false {
            var pattern = project.patterns[index]
            // 68: a drummer's own phrases (`DrumPhrases`) are already played; they stay as played.
            guard !pattern.drums.isEmpty, pattern.template?.hasPrefix(DrumPhrases.templatePrefix) != true else { continue }
            let dice = FeelDice(base: seed ^ (UInt64(index) &* 0x9e37_79b9_7f4a_7c15))
            // The table's velocities, read against each lane's own average: an accent map, not levels.
            let means = lanes.map { cells -> Double in
                let values = cells.compactMap { $0?.velocity }
                return values.isEmpty ? 1 : Double(values.reduce(0, +)) / Double(values.count)
            }
            for (n, hit) in pattern.drums.enumerated() {
                guard hit.take == nil, let lane = lane(pad: hit.pad), hit.tick % step == 0 else { continue }
                let sixteenth = (hit.tick / step) % 16
                guard let cell = lanes[lane][sixteenth] ?? nearest(lanes[lane], sixteenth) else { continue }
                // Where the drummers put it, and a third of their spread (the rest of it is their
                // tempo drifting, which the song's tempo does not), at most a fifth of a sixteenth.
                let wobble = (dice.unit(tick: hit.tick, pitch: hit.pad) * 2 - 1) * Double(min(cell.spread, 250)) / 3
                let thousandths = max(-200, min(200, Double(cell.offset) + wobble))
                let moved = hit.tick + Int((thousandths / 1000 * Double(step)).rounded())
                pattern.drums[n].tick = max(0, min(pattern.length - 1, moved))
                // Their accents, blended with the generator's own dynamics.
                let accent = Double(cell.velocity) / means[lane]
                let velocity = Double(hit.velocity) * (0.35 + 0.65 * accent)
                pattern.drums[n].velocity = max(12, min(127, Int(velocity.rounded())))
            }
            project.patterns[index] = pattern
        }
    }

    /// A step the drummers seldom played borrows the closest step they did (same beat position first).
    static func nearest(_ cells: [Cell?], _ sixteenth: Int) -> Cell? {
        for distance in [4, 8, 2, 1] {
            if let cell = cells[(sixteenth + distance) % 16] ?? cells[(sixteenth + 16 - distance) % 16] { return Cell(0, cell.spread, cell.velocity) }
        }
        return nil
    }
}
