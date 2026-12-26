import Foundation

// MARK: - 57 · F3 Backing under a played or hummed phrase

/// The key a phrase is in: a root, major or minor, and the song's scale when it has one.
public struct PhraseKey: Equatable, Sendable {
    public var root: Int
    public var minor: Bool
    /// A catalog scale id when the song has a scale; nil for plain major or natural minor.
    public var scaleKind: String?
    /// 0…1: how clearly the notes point to this key (1 when the song's scale decides it).
    public var confidence: Double
    public init(root: Int, minor: Bool, scaleKind: String? = nil, confidence: Double) {
        self.root = root; self.minor = minor; self.scaleKind = scaleKind; self.confidence = confidence
    }
    /// "D minor", "D Kurd" (English scale names; the app localizes them).
    public var name: String {
        let root = Chord.roots[((self.root % 12) + 12) % 12]
        if let scaleKind, let kind = ScaleCatalog.kind(scaleKind) { return root + " " + NSLocalizedString(kind.name, comment: "Scale") }
        return root + " " + NSLocalizedString(minor ? "minor" : "major", comment: "Key mode")
    }
}

/// 57 · The key of a melody by Krumhansl–Kessler profiles: each note counts by its length and
/// by how strong the beat it starts on is. When the song has a scale, the song decides.
public enum PhraseKeyFinder {
    static let majorProfile: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minorProfile: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// Weight of a note starting at a tick: beat 1 strongest, then beat 3, beats 2 and 4, off-beats.
    public static func strength(_ tick: Int) -> Double {
        let inBar = ((tick % barTicks) + barTicks) % barTicks
        if inBar == 0 { return 1 }
        if inBar == barTicks / 2 { return 0.8 }
        if inBar % (barTicks / 4) == 0 { return 0.6 }
        return 0.4
    }

    /// Duration- and beat-weighted pitch-class histogram.
    public static func profile(_ notes: [NoteEvent]) -> [Double] {
        var bins = [Double](repeating: 0, count: 12)
        for note in notes { bins[((note.pitch % 12) + 12) % 12] += Double(max(1, note.duration)) / Double(barTicks / 4) * (0.5 + strength(note.tick)) }
        return bins
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
        var num = 0.0, da = 0.0, db = 0.0
        for index in 0..<12 { num += (a[index] - ma) * (b[index] - mb); da += pow(a[index] - ma, 2); db += pow(b[index] - mb, 2) }
        return da > 0 && db > 0 ? num / sqrt(da * db) : 0
    }

    /// The best of the 24 major and minor keys, or nil without notes.
    public static func detect(_ notes: [NoteEvent]) -> PhraseKey? {
        let bins = profile(notes)
        guard bins.contains(where: { $0 > 0 }) else { return nil }
        var scores: [(root: Int, minor: Bool, score: Double)] = []
        for root in 0..<12 {
            let rotated = (0..<12).map { bins[(root + $0) % 12] }
            scores.append((root, false, correlation(rotated, majorProfile)))
            scores.append((root, true, correlation(rotated, minorProfile)))
        }
        scores.sort { $0.score == $1.score ? ($0.root, $0.minor ? 1 : 0) < ($1.root, $1.minor ? 1 : 0) : $0.score > $1.score }
        let best = scores[0], second = scores[1]
        let confidence = max(0, min(1, best.score * 0.6 + (best.score - second.score) * 2))
        return PhraseKey(root: best.root, minor: best.minor, confidence: confidence)
    }

    /// The key to harmonize in: the song's scale when it has one, else the phrase's own key
    /// (the song's key when there are no notes).
    public static func key(for notes: [NoteEvent], project: Project) -> PhraseKey {
        if let scale = project.scale { return PhraseKey(root: project.keyRoot, minor: project.minor, scaleKind: scale.kind, confidence: 1) }
        return detect(notes) ?? PhraseKey(root: project.keyRoot, minor: project.minor, confidence: 0)
    }
}

/// 57 · Chords under a melody, on the device: dynamic programming over bars (or half bars).
/// Each chord from the key's palette earns the melody time it covers, weighted by beat
/// strength, and moves between chords earn a bonus when they are functional (V→I, IV→V, ii→V,
/// vi→IV…). Deterministic.
public enum PhraseHarmonizer {
    static let beatTicks = barTicks / 4

    /// The melody of a track over song bars (ticks from the first bar).
    public static func phrase(_ project: Project, track: Int, bars: ClosedRange<Int>) -> [NoteEvent] {
        MelodyWriting.notes(project, track: track, bars: bars)
    }

    /// The song as it is in the phrase's key: its own scale when it has one, else the key found.
    public static func keyed(_ project: Project, key: PhraseKey) -> Project {
        guard project.scale == nil else { return project }
        var copy = project
        copy.keyRoot = ((key.root % 12) + 12) % 12; copy.minor = key.minor
        return copy
    }

    /// The chords the harmonizer chooses from: the palette's triads and suspensions, then sevenths.
    static func choices(_ keyed: Project) -> [Chord] {
        let palette = ScaleChords.palette(keyed)
        let triads = palette.filter { [.major, .minor].contains($0.quality) }
        let colour = palette.filter { [.sus2, .sus4, .seventh, .m7, .maj7].contains($0.quality) }
        let result = Array((triads + colour).prefix(18))
        return result.isEmpty ? [SongFormBrief.diatonic(keyRoot: keyed.keyRoot, minor: keyed.minor)[0]] : result
    }

    /// Semitones of a chord root above the key root.
    static func degree(_ chord: Chord, key: Int) -> Int { ((chord.root - key) % 12 + 12) % 12 }

    /// How well a chord fits the melody inside a slot (−1…1), weighted by length and beat.
    static func fit(_ chord: Chord, notes: [NoteEvent], start: Int, end: Int, scale: Set<Int>) -> Double {
        let tones = Set(chord.notes.map { (($0 % 12) + 12) % 12 })
        var score = 0.0, total = 0.0
        for note in notes {
            let from = max(start, note.tick), to = min(end, note.tick + note.duration)
            guard to > from else { continue }
            let weight = Double(to - from) / Double(beatTicks) * (note.tick >= start ? PhraseKeyFinder.strength(note.tick) : 0.5)
            let pc = ((note.pitch % 12) + 12) % 12
            total += weight
            if tones.contains(pc) { score += weight * (pc == chord.root ? 1.2 : 1) } else { score -= weight * (scale.contains(pc) ? 0.15 : 0.6) }
        }
        guard total > 0 else { return 0 }
        var value = score / total
        switch chord.quality {
        case .major, .minor: break
        case .dim: value -= 0.15
        case .sus2, .sus4: value -= 0.12
        default: value -= 0.05
        }
        return value
    }

    /// A bonus for a functional move from one chord to the next.
    static func move(_ from: Chord, _ to: Chord, key: Int) -> Double {
        let a = degree(from, key: key), b = degree(to, key: key)
        if a == b { return from.quality == to.quality ? 0.02 : 0.05 }
        let interval = (b - a + 12) % 12
        var bonus = 0.0
        if interval == 5 { bonus += 0.2; if b == 0 { bonus += 0.15 } }          // down a fifth: V→I, ii→V, vi→ii
        if a == 5 && b == 7 { bonus += 0.25 }                                     // IV→V
        if a == 2 && b == 7 { bonus += 0.1 }                                      // ii→V (on top of the fifth)
        if (a == 9 || a == 8) && b == 5 { bonus += 0.2 }                          // vi→IV, ♭VI→iv
        if a == 0 && [5, 7, 9, 8].contains(b) { bonus += 0.12 }                   // I→IV, I→V, I→vi
        if a == 5 && b == 0 { bonus += 0.12 }                                     // plagal IV→I
        if a == 8 && b == 10 { bonus += 0.2 }                                     // ♭VI→♭VII
        if a == 10 && b == 0 { bonus += 0.25 }                                    // ♭VII→i
        if a == 4 && b == 9 { bonus += 0.1 }                                      // iii→vi
        return bonus
    }

    /// Chords for each bar of a phrase (`bars` bars, notes from the first bar), one per bar or
    /// one per half bar. `keyed` is the song in the phrase's key (see `keyed`).
    public static func harmonize(_ notes: [NoteEvent], bars: Int, keyed: Project, halfBars: Bool = false) -> [[BackingEditor.ChordSlot]] {
        guard bars > 0 else { return [] }
        let choices = choices(keyed)
        let perBar = halfBars ? 2 : 1
        let slots = bars * perBar, length = barTicks / perBar
        let scale = keyed.pitchClasses
        let key = keyed.keyRoot
        // Viterbi: best[s][c] is the best score ending slot s on chord c.
        var best = [[Double]](repeating: [Double](repeating: -.infinity, count: choices.count), count: slots)
        var back = [[Int]](repeating: [Int](repeating: 0, count: choices.count), count: slots)
        for slot in 0..<slots {
            let start = slot * length, end = start + length
            for (c, chord) in choices.enumerated() {
                var emission = fit(chord, notes: notes, start: start, end: end, scale: scale)
                if slot == 0 && degree(chord, key: key) == 0 { emission += 0.2 }
                if slot == slots - 1 { emission += degree(chord, key: key) == 0 ? 0.25 : degree(chord, key: key) == 7 ? 0.05 : 0 }
                if slot == 0 { best[slot][c] = emission; continue }
                var top = -Double.infinity, from = 0
                for (p, previous) in choices.enumerated() {
                    let value = best[slot - 1][p] + 0.35 * move(previous, chord, key: key)
                    if value > top { top = value; from = p }
                }
                best[slot][c] = top + emission
                back[slot][c] = from
            }
        }
        var index = best[slots - 1].indices.max { best[slots - 1][$0] < best[slots - 1][$1] } ?? 0
        var path = [Int](repeating: 0, count: slots)
        for slot in stride(from: slots - 1, through: 0, by: -1) { path[slot] = index; index = back[slot][index] }
        return (0..<bars).map { bar in
            let picks = (0..<perBar).map { choices[path[bar * perBar + $0]] }
            if perBar == 2, picks[0] == picks[1] { return [BackingEditor.ChordSlot(picks[0], beats: 4)] }
            return picks.map { BackingEditor.ChordSlot($0, beats: 4 / perBar) }
        }
    }

    /// The share (0…1) of the melody, weighted by length and beat strength, that is a tone of the
    /// chord sounding under it. 1 when there are no notes.
    public static func coverage(_ notes: [NoteEvent], chords: [[BackingEditor.ChordSlot]]) -> Double {
        var events: [(start: Int, end: Int, tones: Set<Int>)] = []
        for (bar, slots) in chords.enumerated() {
            var tick = bar * barTicks
            for slot in slots {
                let end = min((bar + 1) * barTicks, tick + slot.beats * beatTicks)
                events.append((tick, end, Set(slot.chord.notes.map { (($0 % 12) + 12) % 12 })))
                tick = end
            }
        }
        var covered = 0.0, total = 0.0
        for note in notes {
            let pc = ((note.pitch % 12) + 12) % 12
            for event in events {
                let from = max(event.start, note.tick), to = min(event.end, note.tick + note.duration)
                guard to > from else { continue }
                let weight = Double(to - from) * (note.tick >= event.start ? PhraseKeyFinder.strength(note.tick) : 0.5)
                total += weight
                if event.tones.contains(pc) { covered += weight }
            }
        }
        return total > 0 ? covered / total : 1
    }
}

/// 57 · Applies a phrase's chords and backing to the song.
public enum PhraseBacking {
    /// When Claude's chords cover the phrase this much worse than the rules, both are offered.
    public static let margin = 0.15

    public struct Variant: Sendable {
        public var label: String
        public var project: Project
        public var rows: [String]
        public var coverage: Double
        /// True for the chords from the rules on this iPhone.
        public var fromRules: Bool
    }

    public struct Result: Sendable {
        public var key: PhraseKey
        public var variants: [Variant]
        public var planCoverage: Double
        public var rulesCoverage: Double
        public var bars: ClosedRange<Int>
    }

    static func symbols(_ slots: [[BackingEditor.ChordSlot]]) -> String {
        slots.map { bar in bar.map { $0.chord.symbol }.joined(separator: " ") }.joined(separator: " | ")
    }

    /// The plan's chords as slots per bar of the phrase: unknown symbols hold the previous chord
    /// (or take the rules' chord), out-of-scale chords move into the scale, each bar is fitted to
    /// 4 beats, and bars without chords take the rules' chords. Every fix is listed.
    static func slots(_ plan: PhraseBackingTask.Plan, bars: ClosedRange<Int>, project: Project, rules: [[BackingEditor.ChordSlot]], repairs: inout [String]) -> [[BackingEditor.ChordSlot]] {
        var result = [[BackingEditor.ChordSlot]?](repeating: nil, count: bars.count)
        for entry in plan.bars.prefix(64) {
            let bar = entry.bar - 1
            guard bars.contains(bar) else {
                repairs.append(String(format: NSLocalizedString("Bar %d is outside the phrase and was skipped.", comment: "AI repair"), entry.bar)); continue
            }
            let offset = bar - bars.lowerBound
            guard result[offset] == nil else {
                repairs.append(String(format: NSLocalizedString("Bar %d was written twice; the first line was kept.", comment: "AI repair"), entry.bar)); continue
            }
            var slots: [BackingEditor.ChordSlot] = []
            for step in entry.chords.prefix(8) {
                let beats = min(4, max(1, step.beats))
                if var chord = try? Chord.parse(step.symbol) {
                    if project.scale != nil, !ScaleFit.contains(chord, in: project) {
                        let fixed = ScaleChords.nearest(chord, in: project)
                        repairs.append(String(format: NSLocalizedString("%@ is outside the scale and became %@.", comment: "AI repair"), step.symbol, fixed.symbol))
                        chord = fixed
                    }
                    slots.append(.init(chord, beats: beats))
                } else {
                    let held = slots.last?.chord ?? rules[offset].first?.chord ?? SongFormBrief.diatonic(keyRoot: project.keyRoot, minor: project.minor)[0]
                    repairs.append(String(format: NSLocalizedString("Bar %d: the chord %@ was not understood; %@ plays instead.", comment: "AI repair"), entry.bar, step.symbol, held.symbol))
                    slots.append(.init(held, beats: beats))
                }
            }
            guard !slots.isEmpty else { continue }
            let total = BackingEditor.beats(slots)
            if total != 4 {
                repairs.append(String(format: NSLocalizedString("Bar %d: the chords were fitted to 4 beats.", comment: "AI repair"), entry.bar))
                var fitted: [BackingEditor.ChordSlot] = []
                var used = 0
                for slot in slots where used < 4 {
                    let beats = min(slot.beats, 4 - used)
                    fitted.append(.init(slot.chord, beats: beats)); used += beats
                }
                if used < 4, let last = fitted.last { fitted[fitted.count - 1] = .init(last.chord, beats: last.beats + 4 - used) }
                slots = fitted
            }
            result[offset] = slots
        }
        let missing = result.indices.filter { result[$0] == nil }
        if !missing.isEmpty, missing.count < bars.count {
            repairs.append(String(format: NSLocalizedString("%d bars had no chords; the chords from this iPhone fill them.", comment: "AI repair"), missing.count))
        }
        return result.enumerated().map { offset, slots in slots ?? rules[offset] }
    }

    /// The song with chords on the phrase's bars and the backing choices; the melody and every
    /// bar outside the phrase stay as they are.
    static func candidate(_ slots: [[BackingEditor.ChordSlot]], plan: PhraseBackingTask.Plan, bars: ClosedRange<Int>, key: PhraseKey,
                          project: Project, repairs: inout [String]) throws -> (Project, [String]) {
        var result = project
        var rows: [String] = []
        let hadChords = project.sections.contains { !BackingEditor.chordSlots(project, sectionID: $0.id).isEmpty }
        if project.scale == nil, !hadChords, key.confidence >= 0.3, key.root != project.keyRoot || key.minor != project.minor {
            result.keyRoot = key.root; result.minor = key.minor
            rows.append(String(format: NSLocalizedString("Key: %@ (heard in the phrase)", comment: "Phrase backing"), key.name))
        }
        if result.tracks[0].locked == true {
            repairs.append(NSLocalizedString("The chords track is locked, so the chords stay as they are.", comment: "AI repair"))
        } else {
            // Consecutive equal chords inside one part are held, not struck again every bar.
            var runs: [(sectionID: UUID, beat: Int, beats: Int, chord: Chord)] = []
            for (offset, barSlots) in slots.enumerated() {
                let tick = (bars.lowerBound + offset) * barTicks
                guard let section = result.sections.first(where: { $0.start <= tick && tick < $0.start + $0.length }) else { continue }
                var beat = (tick - section.start) / PhraseHarmonizer.beatTicks
                for slot in barSlots {
                    if let last = runs.last, last.sectionID == section.id, last.beat + last.beats == beat, last.chord == slot.chord {
                        runs[runs.count - 1].beats += slot.beats
                    } else { runs.append((section.id, beat, slot.beats, slot.chord)) }
                    beat += slot.beats
                }
            }
            for run in runs { try BackingEditor.setChord(run.chord, atBeat: run.beat, beats: run.beats, sectionID: run.sectionID, in: &result) }
            rows.append(String(format: NSLocalizedString("Chords: %@", comment: "Phrase backing"), symbols(slots)))
        }
        // The backing goes to parts the phrase mostly covers; a rhythm only to the phrase's bars.
        let first = bars.lowerBound * barTicks, last = (bars.upperBound + 1) * barTicks
        var touched: [UUID] = []
        var rhythmTitle = ""
        let preset = BeatPreset.preset(plan.rhythm)
        if preset == nil && plan.rhythm != "none" { repairs.append(String(format: NSLocalizedString("Unknown beat \"%@\": the drums stay as they are.", comment: "AI repair"), plan.rhythm)) }
        for section in result.sections {
            let from = max(first, section.start), to = min(last, section.start + section.length)
            guard to > from else { continue }
            if (to - from) * 2 >= section.length { touched.append(section.id) }
            guard let preset else { continue }
            if BackingEditor.hasHandMadeDrums(result, sectionID: section.id) {
                repairs.append(String(format: NSLocalizedString("%@: your own drums were kept.", comment: "AI repair"), section.name))
            } else if result.tracks[1].locked == true {
                repairs.append(NSLocalizedString("The drums track is locked, so the drums stay as they are.", comment: "AI repair"))
            } else {
                let local = ((from - section.start) / barTicks)..<((to - section.start) / barTicks)
                let whole = local.count == section.length / barTicks
                try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id, bars: whole ? nil : local), in: &result)
                rhythmTitle = NSLocalizedString(preset.title, comment: "Beat")
            }
        }
        let texture = ChordTexture(rawValue: plan.texture)
        let bass = BassStyle(rawValue: plan.bass)
        let energy = SectionEnergy(rawValue: plan.energy)
        if texture == nil { repairs.append(String(format: NSLocalizedString("Unknown texture \"%@\" was left out.", comment: "AI repair"), plan.texture)) }
        if bass == nil { repairs.append(String(format: NSLocalizedString("Unknown bass style \"%@\" was left out.", comment: "AI repair"), plan.bass)) }
        if energy == nil { repairs.append(String(format: NSLocalizedString("Unknown energy \"%@\" was left out.", comment: "AI repair"), plan.energy)) }
        let hasBass = result.tracks.contains { $0.role == .bass }
        if bass != nil, !hasBass, !touched.isEmpty { repairs.append(NSLocalizedString("The song has no bass track, so the bass style was left out.", comment: "AI repair")) }
        if !touched.isEmpty, texture != nil || (bass != nil && hasBass) || energy != nil {
            try BackingEditor.update(touched, in: &result) { backing in
                if let texture { backing.texture = texture == .sustain ? nil : texture }
                if let bass, hasBass { backing.bass = bass }
                if let energy { backing.energy = energy == .normal ? nil : energy }
            }
        }
        let parts = [rhythmTitle.isEmpty ? nil : rhythmTitle, bass.flatMap { hasBass ? NSLocalizedString($0.title, comment: "Bass style") : nil },
                     texture.map { NSLocalizedString($0.title, comment: "Texture") }].compactMap { $0 }
        if !parts.isEmpty { rows.append(parts.joined(separator: " · ")) }
        result.removeUnusedPatterns()
        try result.validate()
        return (result, rows)
    }

    /// Checks the plan, builds Claude's version and, when its chords cover the phrase clearly
    /// worse than the rules' chords, the rules' version as a second variant.
    public static func result(_ plan: PhraseBackingTask.Plan, input: PhraseBackingTask.Input) throws -> ClaudeTaskResult<Result> {
        let project = input.project
        try project.validate()
        guard MelodyWriting.fits(input.bars, in: project) else { throw GeneratorError.outsideSong }
        guard let track = project.tracks.firstIndex(where: { $0.id == input.trackID }), project.tracks[track].role == .melody else { throw GeneratorError.noMelody }
        let notes = PhraseHarmonizer.phrase(project, track: track, bars: input.bars)
        guard !notes.isEmpty else { throw GeneratorError.noMelody }
        let key = PhraseKeyFinder.key(for: notes, project: project)
        let keyed = PhraseHarmonizer.keyed(project, key: key)
        let rules = PhraseHarmonizer.harmonize(notes, bars: input.bars.count, keyed: keyed, halfBars: input.halfBars != (input.variation % 2 == 1))
        var repairs: [String] = []
        let chosen = slots(plan, bars: input.bars, project: project, rules: rules, repairs: &repairs)
        let planCoverage = PhraseHarmonizer.coverage(notes, chords: chosen)
        let rulesCoverage = PhraseHarmonizer.coverage(notes, chords: rules)
        let coverageRow = { (value: Double) in String(format: NSLocalizedString("Chord tones under %d%% of the phrase", comment: "Phrase backing"), Int((value * 100).rounded())) }
        var variants: [Variant] = []
        let (main, rows) = try candidate(chosen, plan: plan, bars: input.bars, key: key, project: project, repairs: &repairs)
        let same = chosen == rules
        variants.append(Variant(label: "A", project: main, rows: rows + [coverageRow(planCoverage)], coverage: planCoverage, fromRules: same))
        if !same, planCoverage + margin < rulesCoverage {
            var ignored: [String] = []
            let (alternative, alternativeRows) = try candidate(rules, plan: plan, bars: input.bars, key: key, project: project, repairs: &ignored)
            variants.append(Variant(label: "B", project: alternative, rows: alternativeRows + [coverageRow(rulesCoverage)], coverage: rulesCoverage, fromRules: true))
            repairs.append(NSLocalizedString("The chords from this iPhone fit the phrase better: compare B.", comment: "AI repair"))
        }
        return ClaudeTaskResult(output: Result(key: key, variants: variants, planCoverage: planCoverage, rulesCoverage: rulesCoverage, bars: input.bars),
                                explanation: plan.explanation, repairs: MelodyWriting.unique(repairs), baseRevision: project.revision)
    }

    /// The rules' plan: harmonized chords and backing templates that suit the song.
    public static func offlinePlan(_ input: PhraseBackingTask.Input) -> PhraseBackingTask.Plan? {
        let project = input.project
        guard MelodyWriting.fits(input.bars, in: project), let track = project.tracks.firstIndex(where: { $0.id == input.trackID }),
              project.tracks[track].role == .melody else { return nil }
        let notes = PhraseHarmonizer.phrase(project, track: track, bars: input.bars)
        guard !notes.isEmpty else { return nil }
        let key = PhraseKeyFinder.key(for: notes, project: project)
        let keyed = PhraseHarmonizer.keyed(project, key: key)
        let rules = PhraseHarmonizer.harmonize(notes, bars: input.bars.count, keyed: keyed, halfBars: input.halfBars != (input.variation % 2 == 1))
        let genre = songGenre(project)
        let (texture, bass) = RulesBackingComposer.defaults(for: genre)
        let beat = RulesBackingComposer.rhythm(for: genre, bpm: project.bpm, variation: input.variation / 2, kit: HandDrums.kit(of: project))
        let bars = rules.enumerated().map { offset, slots in
            PhraseBackingTask.Plan.Bar(bar: input.bars.lowerBound + offset + 1, chords: slots.map { .init(symbol: ClaudeBacking.symbol($0.chord), beats: $0.beats) })
        }
        let explanation = String(format: NSLocalizedString("Chords from %@ that hold the phrase's strong notes. Backing: %@.", comment: "Phrase backing"),
                                 key.name, NSLocalizedString(genre.title, comment: "Genre"))
        return PhraseBackingTask.Plan(explanation: explanation, bars: bars, rhythm: beat?.id ?? "none", bass: bass.rawValue, texture: texture.rawValue, energy: SectionEnergy.normal.rawValue)
    }

    /// The genre the song already uses (its first ready beat), a handpan's hand drums, or pop.
    static func songGenre(_ project: Project) -> BeatPreset.Genre {
        if let genre = project.sections.compactMap({ $0.backing?.rhythm }).compactMap(BeatPreset.preset).first?.genre { return genre }
        return project.scale?.layout != nil ? .acoustic : .pop
    }
}

/// 57 · A backing under a phrase as a task of the shared AI layer.
public enum PhraseBackingTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        /// The melody track the phrase is on.
        public var trackID: UUID
        /// Song bars of the phrase (0-based, inclusive).
        public var bars: ClosedRange<Int>
        /// A chord every half bar instead of every bar.
        public var halfBars: Bool
        public var language: String
        public var variation: Int
        public var styleMemory: String?
        public init(project: Project, trackID: UUID, bars: ClosedRange<Int>, halfBars: Bool = false, language: String = "en", variation: Int = 0, styleMemory: String? = nil) {
            self.project = project; self.trackID = trackID; self.bars = bars; self.halfBars = halfBars
            self.language = language; self.variation = variation; self.styleMemory = styleMemory
        }
    }
    public struct Plan: Codable, Equatable, Sendable {
        public struct Bar: Codable, Equatable, Sendable {
            public var bar: Int
            public var chords: [BackingPlan.ChordStep]
            public init(bar: Int, chords: [BackingPlan.ChordStep]) { self.bar = bar; self.chords = chords }
        }
        public var explanation: String
        public var bars: [Bar]
        public var rhythm: String
        public var bass: String
        public var texture: String
        public var energy: String
        public init(explanation: String, bars: [Bar], rhythm: String, bass: String, texture: String, energy: String) {
            self.explanation = explanation; self.bars = bars; self.rhythm = rhythm; self.bass = bass; self.texture = texture; self.energy = energy
        }
    }
    public typealias Output = PhraseBacking.Result

    public static let profile = ClaudeTaskProfile(id: "phrase-backing", tier: .heavy, maxTokens: 4000, scopes: [.music, .notes])

    public static let instructions = """
    TASK: A BACKING UNDER A PHRASE
    The musician played or hummed a phrase (the melody lines in the request). Choose chords that support it and a backing.
    - bars: one entry per phrase bar, bar = the song bar counted from 1; chords {symbol, beats} whose beats add up to 4 \
    (one chord per bar, or two of 2 beats where the melody clearly changes harmony).
    - Put chord tones under the long notes and the notes on beats 1 and 3; passing notes need not be chord tones.
    - Prefer functional moves (V→I, IV→V, ii→V, vi→IV) and end the phrase on the home chord or the dominant.
    - When the song has a scale, use only chords inside it.
    - rhythm, bass, texture, energy: from the primer's lists; rhythm none keeps the drums. Keep the backing light under \
    a melody (handpan or ambient: handpan, pad, arpeggio, ostinato).
    - explanation: one short sentence.
    """

    public static var schema: JSONValue {
        let chord = Schema.object(["symbol": Schema.string("Chord symbol such as Am, F#m7, Bbmaj7, Dsus4"), "beats": Schema.int("Beats; a bar's chords add up to 4")])
        let bar = Schema.object(["bar": Schema.int("Song bar from 1"), "chords": Schema.array(chord)])
        return Schema.object([
            "explanation": Schema.string("One short sentence in the musician's language"),
            "bars": Schema.array(bar),
            "rhythm": Schema.oneOf(BeatPreset.library.map(\.id) + ["none"]),
            "bass": Schema.oneOf(BassStyle.allCases.map(\.rawValue)),
            "texture": Schema.oneOf(ChordTexture.allCases.map(\.rawValue)),
            "energy": Schema.oneOf(SectionEnergy.allCases.map(\.rawValue)),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        guard MelodyWriting.fits(input.bars, in: project) else { throw GeneratorError.outsideSong }
        guard let track = project.tracks.firstIndex(where: { $0.id == input.trackID }), project.tracks[track].role == .melody else { throw GeneratorError.noMelody }
        let notes = PhraseHarmonizer.phrase(project, track: track, bars: input.bars)
        guard !notes.isEmpty else { throw GeneratorError.noMelody }
        let key = PhraseKeyFinder.key(for: notes, project: project)
        var lines = [ClaudePipeline.header(task: "a backing under a phrase", language: input.language, variation: input.variation)]
        lines.append("The phrase: \(SongDigest.trackTitle(project, index: track)), \(MelodyWriting.span(input.bars)). Write chords for each of these bars\(input.halfBars ? ", a chord every half bar where it helps" : "").")
        lines.append("The phrase sounds in \(ClaudeBacking.roots[key.root]) \(key.minor ? "minor" : "major")\(project.scale != nil ? " (the song's scale)" : "").")
        lines.append(SongDigest.text(project, focus: .bars(input.bars), detail: [.harmony, .backing, .notes]))
        if let style = input.styleMemory, !style.isEmpty { lines.append("Musician usually: " + String(style.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> Plan? { PhraseBacking.offlinePlan(input) }

    public static func fixturePlan(_ input: Input) -> Plan {
        var fixed = input
        fixed.variation = 0
        var plan = PhraseBacking.offlinePlan(fixed) ?? Plan(explanation: "", bars: [], rhythm: "none", bass: BassStyle.held.rawValue, texture: ChordTexture.pad.rawValue, energy: SectionEnergy.calm.rawValue)
        plan.explanation = "Fixture: chords under the phrase with a light backing."
        return plan
    }

    public static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output> {
        try PhraseBacking.result(plan, input: input)
    }
}
