import Foundation
import MusicDomain

// 60 · LoopForge (group R): about 2,000 note loops from our own engines, released as CC0.
//
// | Family | Source | Loops |
// |---|---|---|
// | drums | the 62 `BeatPreset` beats × 13 session-player settings (complexity, intensity, fills) | 800 |
// | bass | the beats' bass lines, then `BackingRender` bass styles × versions over chord cycles | 400 |
// | chords | `BackingRender` textures × versions × feel over chord cycles; the handpan ripple in the 9 handpans | 500 |
// | melody | `MelodySketcher.inScale` phrases and `OstinatoWriter` figures in every catalog scale | 300 |
//
// Everything is written in C (or A for minor, the root is always 0) and stored as scale degrees of
// the loop's mode, so a loop lands in any key. Every random choice is seeded and every track id is
// pinned, so the same code writes the same bytes (`LoopForge verify` checks it).
enum Generator {
    static let step = barTicks / 16
    static let targets: [LoopFamily: Int] = [.drums: 800, .bass: 400, .chords: 500, .melody: 300]

    struct Mode { let id: String; let intervals: [Int]; let minor: Bool }
    static let major = Mode(id: "major", intervals: [0, 2, 4, 5, 7, 9, 11], minor: false)
    static let minor = Mode(id: "minor", intervals: [0, 2, 3, 5, 7, 8, 10], minor: true)

    /// A chord cycle in scale degrees and how many chords play in a bar.
    struct Cycle { let name: String; let degrees: [Int]; let mode: Mode; let perBar: Int
        var bars: Int { max(1, degrees.count / perBar) }
    }

    static let progressions: [(String, [Int], Mode)] = [
        ("I-V-vi-IV", [0, 4, 5, 3], major), ("I-vi-IV-V", [0, 5, 3, 4], major), ("ii-V-I-I", [1, 4, 0, 0], major), ("I-IV-I-V", [0, 3, 0, 4], major), ("I-IV", [0, 3], major),
        ("i-VI-III-VII", [0, 5, 2, 6], minor), ("i-iv-v-i", [0, 3, 4, 0], minor), ("i-VII-VI-VII", [0, 6, 5, 6], minor), ("i-iv", [0, 3], minor), ("i", [0], minor),
    ]

    /// Every progression one chord a bar, and the four-chord ones also two chords a bar.
    static var cycles: [Cycle] {
        progressions.flatMap { name, degrees, mode -> [Cycle] in
            var result = [Cycle(name: name, degrees: degrees, mode: mode, perBar: 1)]
            if degrees.count == 4 { result.append(Cycle(name: name, degrees: degrees, mode: mode, perBar: 2)) }
            return result
        }
    }

    // MARK: Building blocks

    /// A pinned UUID, so `FeelDice` rolls the same on every run.
    static func pinned(_ salt: UInt8, _ index: Int) -> UUID {
        UUID(uuid: (0x60, 0x4c, 0x6f, 0x6f, 0x70, salt, UInt8(index & 0xff), 0x40, 0x80, 0, 0, 0, 0, 0, 0, UInt8(index & 0xff)))
    }

    static func song(bars: Int, bpm: Double, minor: Bool, scale: PitchSet? = nil, bass: Bool = true) -> Project {
        var project = Project(name: "LoopForge", bars: bars)
        project.bpm = bpm; project.keyRoot = 0; project.minor = minor; project.scale = scale
        if bass { project.tracks.append(Track(role: .bass)) }
        for index in project.tracks.indices { project.tracks[index].id = pinned(0x01, index) }
        return project
    }

    /// The triad on a degree of a seven-note mode.
    static func chord(_ degree: Int, _ intervals: [Int]) -> Chord {
        let count = intervals.count
        let root = intervals[degree % count]
        let third = (intervals[(degree + 2) % count] - root + 12) % 12, fifth = (intervals[(degree + 4) % count] - root + 12) % 12
        return Chord(root: root, quality: third == 3 ? (fifth == 6 ? .dim : .minor) : .major)
    }

    static func numeral(_ degree: Int, _ intervals: [Int]) -> String {
        let romans = ["I", "II", "III", "IV", "V", "VI", "VII"]
        let chord = chord(degree, intervals)
        switch chord.quality {
        case .major: return romans[degree % 7]
        case .dim: return romans[degree % 7].lowercased() + "°"
        default: return romans[degree % 7].lowercased()
        }
    }

    static func chordEvents(_ cycle: Cycle) -> [ChordEvent] {
        let span = barTicks / cycle.perBar
        return cycle.degrees.enumerated().map { ChordEvent(tick: $0.offset * span, duration: span, chord: chord($0.element, cycle.mode.intervals)) }
    }

    /// (tick, duration, degree, octave, velocity) rows of pitches written over root 0 in `intervals`.
    struct Tone { let tick: Int; let duration: Int; let pitch: Int; let velocity: Int }
    static func rows(_ notes: [CompiledNote], intervals: [Int], length: Int) -> [[Int]] {
        rows(notes.map { Tone(tick: $0.tick, duration: $0.duration, pitch: $0.pitch, velocity: $0.velocity) }, intervals: intervals, length: length)
    }
    static func rows(_ notes: [Tone], intervals: [Int], length: Int) -> [[Int]] {
        notes.compactMap { note -> [Int]? in
            guard note.tick >= 0, note.tick < length else { return nil }
            var pitch = note.pitch
            if !intervals.contains(((pitch % 12) + 12) % 12) {
                for distance in 1...6 {
                    if intervals.contains(((pitch - distance) % 12 + 12) % 12) { pitch -= distance; break }
                    if intervals.contains(((pitch + distance) % 12 + 12) % 12) { pitch += distance; break }
                }
            }
            guard let degree = intervals.firstIndex(of: ((pitch % 12) + 12) % 12) else { return nil }
            let octave = min(8, max(0, pitch / 12 - 1))
            return [note.tick, max(1, min(note.duration, length - note.tick)), degree, octave, min(127, max(1, note.velocity))]
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    static func tempo(_ genre: BeatPreset.Genre) -> ClosedRange<Int> {
        switch genre {
        case .lofi: 70...95
        case .rnb: 65...100
        case .jazz: 80...140
        case .boomBap, .westCoast: 80...100
        case .trap, .drill, .phonk: 130...160
        case .house, .garage: 118...132
        case .techno: 124...140
        case .dnb, .jersey: 140...175
        case .reggaeton, .afro: 88...110
        case .funk: 100...125
        case .rock: 100...150
        case .synthwave: 90...120
        case .pop: 90...130
        case .world, .acoustic: 70...120
        default: 90...130
        }
    }

    struct Draft { let family: LoopFamily; let genre: BeatPreset.Genre?; let instrument: String?; let bars: Int; let bpm: ClosedRange<Int>
        let mode: String; let degrees: [[Int]]?; let hits: [[Int]]?; let chords: [String]?; let tags: [String]; let energy: Int; let complexity: Int
        var key: String { "\(family.rawValue)|\(bars)|\(mode)|\(degrees ?? [])|\(hits ?? [])" }
    }

    // MARK: The library

    static func library() -> LoopLibrary {
        var entries: [LoopEntry] = []
        for family in LoopFamily.allCases {
            var seen = Set<String>(), counters: [String: Int] = [:]
            let drafts: [Draft] = switch family {
            case .drums: drums()
            case .bass: bass()
            case .chords: chords()
            case .melody: melodies()
            }
            for draft in drafts where entries.filter({ $0.family == family }).count < (targets[family] ?? 0) {
                guard seen.insert(draft.key).inserted, !(draft.degrees ?? [[0]]).isEmpty, !(draft.hits ?? [[0]]).isEmpty else { continue }
                let group = draft.genre?.rawValue ?? draft.mode
                counters[group, default: 0] += 1
                let id = String(format: "%@.%@.%03d", family.rawValue, group, counters[group] ?? 0)
                entries.append(LoopEntry(id: id, family: family, genre: draft.genre, instrument: draft.instrument, bars: draft.bars, bpm: draft.bpm, mode: draft.mode,
                                         degrees: draft.degrees, hits: draft.hits, chords: draft.chords, tags: draft.tags, energy: draft.energy, complexity: draft.complexity))
            }
        }
        return LoopLibrary(loops: entries)
    }

    // MARK: Drums

    static let drumSettings: [(complexity: Double, intensity: Double, fill: Bool)] = [
        (0.5, 0.5, false), (0.25, 0.5, false), (0.75, 0.5, false), (0.5, 0.25, false), (0.5, 0.75, false), (1, 0.75, false), (0, 0.25, false),
        (0.75, 1, false), (0.25, 0.25, false), (0.5, 0.5, true), (0.75, 0.75, true), (1, 1, true), (0.25, 0.5, true),
        (1, 0.5, false), (0.5, 1, false), (0, 0.5, false), (0.5, 0, false), (0.75, 0.25, false), (0, 0.5, true), (1, 0.25, true),
    ]

    /// 82 · The beats the loops are made of: a loop plays on any kit, and the tabla cycles only make sense on the tabla
    /// (84: so do the darbuka's on the frame-drum kit). 84: the drums of film music are written for a whole song.
    static let loopBeats = BeatPreset.library.filter { !$0.playsOwnKit && !$0.id.hasPrefix("film-") }

    static func drums() -> [Draft] {
        var drafts: [Draft] = []
        for setting in drumSettings {
            for preset in loopBeats {
                let draft = BeatDraft(preset, recordedKits: false)
                let barsOwn = max(1, preset.steps / 16)
                let bars = setting.fill ? 4 : barsOwn
                var project = song(bars: bars, bpm: Double(preset.bpm), minor: preset.minor, bass: false)
                let events = draft.drumEvents()
                var pattern: [DrumEvent] = []
                for repeatIndex in 0..<(bars / barsOwn) {
                    for event in events {
                        var copy = event
                        // On the grid: swing comes back after the players.
                        copy.tick = (event.tick / step) * step + repeatIndex * barsOwn * barTicks
                        pattern.append(copy)
                    }
                }
                project.patterns[1].drums = pattern
                var players = SessionPlayers(drums: PlayerAxes(complexity: setting.complexity, intensity: setting.intensity))
                if setting.fill { players.fills = FillSettings(amount: .some, complexity: setting.complexity) }
                project.sections[0].backing = SectionBacking(rhythm: preset.id, players: players.stored)
                let swing = Int(((max(0.5, min(0.75, preset.swing)) - 0.5) * 480).rounded())
                let hits = Compiler.notes(project).filter { $0.track == 1 && $0.pad >= 0 }.map { note -> [Int] in
                    let tick = note.tick % (2 * step) == step ? note.tick + swing : note.tick
                    return [min(bars * barTicks - 1, tick), note.pad, note.velocity]
                }.sorted { $0.lexicographicallyPrecedes($1) }
                var tags = [preset.genre.rawValue, preset.title.lowercased()]
                if setting.fill { tags.append("fill") }
                if preset.swing > 0.52 { tags.append("swing") }
                if preset.kit.rawValue.contains("808") || preset.bass == .sub808 { tags.append("808") }
                let range = max(40, preset.bpm * 9 / 10)...min(240, preset.bpm * 11 / 10)
                drafts.append(Draft(family: .drums, genre: preset.genre, instrument: loopKit(preset), bars: bars, bpm: range, mode: "any", degrees: nil, hits: hits,
                                    chords: nil, tags: tags, energy: Int((setting.intensity * 4).rounded()), complexity: Int((setting.complexity * 4).rounded())))
            }
        }
        return drafts
    }

    /// The drum loop's instrument as the shipped library names it (build 63's beat kits). Frozen here:
    /// `BeatPreset.recordedKit` now follows the wider genre mapping, and the shipped bytes must not move.
    static func loopKit(_ preset: BeatPreset) -> String? {
        let id: String?
        switch (preset.genre, preset.kit) {
        case (_, .brushes), (.jazz, _): id = "kit-brushes"
        case (.rock, _): id = "kit-rock"
        case (.funk, _), (.pop, _), (.rnb, _): id = "kit-studio"
        case (.acoustic, _): id = "kit-cajon"
        default: id = nil
        }
        return id.flatMap { InstrumentCatalog.entry($0)?.isKit == true ? $0 : nil }
    }

    // MARK: Bass

    static let bassInstruments = ["bass-finger", "bass-vintage", "bass-flatwound", "upright-pizz"]

    static func bass() -> [Draft] {
        var drafts: [Draft] = []
        // The beats' own bass lines first: each genre's idiom.
        for preset in loopBeats {
            let draft = BeatDraft(preset, recordedKits: false)
            guard !draft.bassNotes.isEmpty else { continue }
            let bars = max(1, preset.steps / 16)
            let mode = preset.minor ? minor : major
            let notes = draft.bassNotes.map { note in
                Tone(tick: note.step * step, duration: max(1, note.length * step * 9 / 10), pitch: 36 + note.semitones, velocity: 96)
            }
            let is808 = [FactorySynth.sub808, .punch808, .dirty808].contains(preset.bass ?? .fingerBass)
            let instrument: String? = is808 || preset.bass == .synthBass || preset.bass == .reese || preset.bass == .acid ? nil : bassInstruments[drafts.count % bassInstruments.count]
            drafts.append(Draft(family: .bass, genre: preset.genre, instrument: instrument, bars: bars, bpm: max(40, preset.bpm * 9 / 10)...min(240, preset.bpm * 11 / 10),
                                mode: mode.id, degrees: rows(notes, intervals: mode.intervals, length: bars * barTicks), hits: nil, chords: nil,
                                tags: [preset.genre.rawValue, "bass line"] + (is808 ? ["808"] : []), energy: 2, complexity: 2))
        }
        // Bass styles over chord cycles.
        let genres: [BassStyle: [BeatPreset.Genre]] = [.held: [.pop, .lofi, .rnb], .eighths: [.rock, .pop, .synthwave], .rootFifth: [.pop, .acoustic, .world],
                                                       .octaves: [.funk, .house, .synthwave], .walking: [.jazz, .rnb], .syncopated: [.funk, .rnb, .afro], .ostinato: [.world, .acoustic]]
        for (energy, feel) in [(SectionEnergy.normal, FeelLevel?.none), (.dense, nil), (.calm, nil), (.normal, .natural), (.dense, .loose)] {
            for style in BassStyle.allCases {
                for cycle in cycles {
                    var project = song(bars: cycle.bars, bpm: 100, minor: cycle.mode.minor)
                    project.patterns[0].chords = chordEvents(cycle)
                    project.sections[0].backing = SectionBacking(bass: style, energy: energy == .normal ? nil : energy, feel: feel)
                    let notes = Compiler.notes(project).filter { $0.track == 2 }
                    let options = genres[style] ?? [.pop]
                    let genre = options[(drafts.count + cycle.degrees.count) % options.count]
                    let level = energy == .calm ? 1 : energy == .normal ? 2 : 3
                    drafts.append(Draft(family: .bass, genre: genre, instrument: bassInstruments[drafts.count % bassInstruments.count], bars: cycle.bars, bpm: tempo(genre),
                                        mode: cycle.mode.id, degrees: rows(notes, intervals: cycle.mode.intervals, length: cycle.bars * barTicks), hits: nil,
                                        chords: cycle.degrees.map { numeral($0, cycle.mode.intervals) }, tags: [genre.rawValue, style.rawValue, cycle.name] + (feel == nil ? [] : ["natural"]),
                                        energy: level, complexity: style == .held ? 0 : style == .walking || style == .syncopated ? 3 : 2))
                }
            }
        }
        return drafts
    }

    // MARK: Chords

    static let textureInstruments: [ChordTexture: [String]] = [
        .sustain: ["piano-v2", "rhodes", "organ-drawbar"], .pad: ["strings-ensemble", "strings-tremolo"], .pulse: ["rhodes", "electric-muted", "piano-v2"],
        .offbeat: ["organ-drawbar", "electric-clean", "rhodes"], .strum: ["steel-guitar", "nylon-guitar-v2", "electric-clean", "ukulele"],
        .arpeggio: ["concert-harp", "piano-v2", "electric-clean"], .broken: ["piano-v2", "upright-piano", "grand-steinway"], .handpan: ["hang"],
    ]
    static let textureGenres: [ChordTexture: [BeatPreset.Genre]] = [
        .sustain: [.pop, .rnb, .lofi, .jazz], .pad: [.pop, .rnb, .world], .pulse: [.pop, .house, .synthwave, .funk], .offbeat: [.reggaeton, .house, .funk, .garage],
        .strum: [.acoustic, .rock, .pop, .world], .arpeggio: [.pop, .synthwave, .world, .acoustic], .broken: [.pop, .jazz, .rnb, .lofi], .handpan: [.acoustic, .world],
    ]

    static func chords() -> [Draft] {
        var drafts: [Draft] = []
        let plain = ChordTexture.allCases.filter { $0 != .handpan }
        func add(_ cycle: Cycle, texture: ChordTexture, energy: SectionEnergy, feel: FeelLevel?, scale: ScaleKind? = nil) {
            var project = song(bars: cycle.bars, bpm: 100, minor: cycle.mode.minor, scale: scale?.pitchSet(), bass: false)
            project.patterns[0].chords = chordEvents(cycle)
            project.sections[0].backing = SectionBacking(texture: texture == .sustain ? nil : texture, energy: energy == .normal ? nil : energy, feel: feel).stored
            let intervals = scale?.intervals ?? cycle.mode.intervals
            let notes = Compiler.notes(project).filter { $0.track == 0 }
            let instruments = textureInstruments[texture] ?? ["piano-v2"], genres = textureGenres[texture] ?? [.pop]
            let genre = genres[drafts.count % genres.count]
            let level = energy == .calm ? 1 : energy == .normal ? 2 : 3
            var tags = [genre.rawValue, texture.rawValue, cycle.name]
            if feel != nil { tags.append("natural") }
            drafts.append(Draft(family: .chords, genre: genre, instrument: instruments[drafts.count % instruments.count], bars: cycle.bars, bpm: tempo(genre),
                                mode: scale?.id ?? cycle.mode.id, degrees: rows(notes, intervals: intervals, length: cycle.bars * barTicks), hits: nil,
                                chords: cycle.degrees.map { numeral($0, intervals.count == 7 ? intervals : cycle.mode.intervals) }, tags: tags,
                                energy: level, complexity: [.arpeggio, .broken, .strum].contains(texture) ? 3 : texture == .sustain ? 1 : 2))
        }
        for energy in [SectionEnergy.normal, .dense, .calm] {
            for texture in plain { for cycle in cycles { add(cycle, texture: texture, energy: energy, feel: nil) } }
        }
        for texture in plain { for cycle in cycles { add(cycle, texture: texture, energy: .normal, feel: .natural) } }
        for handpan in ScaleCatalog.handpans {
            let drone = Cycle(name: "drone", degrees: [0], mode: minor, perBar: 1)
            for energy in [SectionEnergy.normal, .dense, .calm] { add(drone, texture: .handpan, energy: energy, feel: nil, scale: handpan) }
        }
        return drafts
    }

    // MARK: Melodies

    static let leadInstruments: [String?] = ["sax-alto", "concert-flute", "trumpet", "violin-solo", "vibes", "clarinet", "electric-clean", nil]
    static let ostinatoInstruments = ["kalimba", "concert-marimba", "vibes", "glockenspiel"]

    static func melodies() -> [Draft] {
        var drafts: [Draft] = []
        func add(_ notes: [NoteEvent], bars: Int, mode: String, intervals: [Int], instrument: String?, genre: BeatPreset.Genre, tags: [String], energy: Int, complexity: Int) {
            let compiled = notes.map { Tone(tick: $0.tick, duration: $0.duration, pitch: $0.pitch, velocity: $0.velocity) }
            drafts.append(Draft(family: .melody, genre: genre, instrument: instrument, bars: bars, bpm: tempo(genre), mode: mode,
                                degrees: rows(compiled, intervals: intervals, length: bars * barTicks), hits: nil, chords: nil, tags: tags, energy: energy, complexity: complexity))
        }
        let densities: [Double] = [0.2, 0.5, 0.8]
        let melodyGenres: [BeatPreset.Genre] = [.pop, .rnb, .lofi, .jazz, .synthwave, .world]
        // Phrases over the chord cycles.
        for (index, entry) in progressions.enumerated() {
            let cycle = Cycle(name: entry.0, degrees: entry.1, mode: entry.2, perBar: 1)
            let bars = max(2, cycle.bars)
            var project = song(bars: bars, bpm: 100, minor: cycle.mode.minor, bass: false)
            let chords = (0..<bars).map { ChordEvent(tick: $0 * barTicks, duration: barTicks, chord: chord(cycle.degrees[$0 % cycle.degrees.count], cycle.mode.intervals)) }
            project.patterns[0].chords = chords
            for density in densities {
                for seed in 1...5 {
                    let notes = MelodySketcher.inScale(chords: chords, length: bars * barTicks, project: project, density: density, seed: UInt64(index * 100 + seed))
                    let genre = melodyGenres[(index + seed) % melodyGenres.count]
                    add(notes, bars: bars, mode: cycle.mode.id, intervals: cycle.mode.intervals, instrument: leadInstruments[(index + seed) % leadInstruments.count], genre: genre,
                        tags: [genre.rawValue, "lead", "phrase", cycle.name], energy: Int(density * 4), complexity: Int(density * 4))
                }
            }
        }
        // Phrases in the other plain scales, over the root.
        let plainScales = ScaleCatalog.all.filter { !$0.isHandpan && $0.id != "major" && $0.id != "minor" }
        for (index, scale) in plainScales.enumerated() {
            var project = song(bars: 2, bpm: 100, minor: scale.pitchSet().isMinor, scale: scale.pitchSet(), bass: false)
            let root = [ChordEvent(tick: 0, duration: 2 * barTicks, chord: Chord(root: 0, quality: scale.pitchSet().isMinor ? .minor : .major))]
            project.patterns[0].chords = root
            for density in densities {
                for seed in 1...3 {
                    let notes = MelodySketcher.inScale(chords: root, length: 2 * barTicks, project: project, density: density, seed: UInt64(1000 + index * 10 + seed))
                    let genre = melodyGenres[(index + seed) % melodyGenres.count]
                    add(notes, bars: 2, mode: scale.id, intervals: scale.intervals, instrument: leadInstruments[(index + seed) % leadInstruments.count], genre: genre,
                        tags: [genre.rawValue, "lead", scale.id], energy: Int(density * 4), complexity: Int(density * 4))
                }
            }
        }
        // Handpan phrases and ostinatos on the instrument's own notes; ostinatos in the plain scales.
        for (index, handpan) in ScaleCatalog.handpans.enumerated() {
            var project = song(bars: 2, bpm: 90, minor: true, scale: handpan.pitchSet(), bass: false)
            let root = [ChordEvent(tick: 0, duration: 2 * barTicks, chord: Chord(root: 0, quality: handpan.pitchSet().isMinor ? .minor : .major))]
            project.patterns[0].chords = root
            for density in [0.3, 0.7] {
                for seed in 1...2 {
                    let notes = MelodySketcher.inScale(chords: root, length: 2 * barTicks, project: project, density: density, seed: UInt64(2000 + index * 10 + seed))
                    add(notes, bars: 2, mode: handpan.id, intervals: handpan.intervals, instrument: "hang", genre: seed == 1 ? .acoustic : .world,
                        tags: ["handpan", handpan.id, "phrase"], energy: Int(density * 4), complexity: 2)
                }
            }
            for figure in OstinatoWriter.Figure.allCases {
                for sparse in [false, true] {
                    let notes = OstinatoWriter.write(chords: root, length: barTicks, project: project, figure: figure, seed: UInt64(3000 + index), sparse: sparse)
                    add(notes, bars: 1, mode: handpan.id, intervals: handpan.intervals, instrument: "hang", genre: .acoustic,
                        tags: ["handpan", handpan.id, "ostinato", figure.rawValue], energy: sparse ? 1 : 2, complexity: sparse ? 1 : 2)
                }
            }
        }
        for (index, scale) in ([ScaleCatalog.kind("major"), ScaleCatalog.kind("minor")].compactMap { $0 } + plainScales).enumerated() {
            var project = song(bars: 1, bpm: 100, minor: scale.pitchSet().isMinor, scale: scale.pitchSet(), bass: false)
            let root = [ChordEvent(tick: 0, duration: barTicks, chord: Chord(root: 0, quality: scale.pitchSet().isMinor ? .minor : .major))]
            project.patterns[0].chords = root
            for figure in OstinatoWriter.Figure.allCases {
                let notes = OstinatoWriter.write(chords: root, length: barTicks, project: project, figure: figure, seed: UInt64(4000 + index))
                add(notes, bars: 1, mode: scale.id, intervals: scale.intervals, instrument: ostinatoInstruments[index % ostinatoInstruments.count], genre: .world,
                    tags: ["ostinato", scale.id, figure.rawValue], energy: 2, complexity: 2)
            }
        }
        return drafts
    }
}
