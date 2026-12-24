import Foundation

// MARK: - 57 · F5 Regenerate only this part

/// The lane of a part that new variants replace; everything else stays as it is.
public enum PartRole: String, CaseIterable, Sendable {
    case chords, backing, melody
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .chords: "Chords"
        case .backing: "Backing"
        case .melody: "Melody"
        }
    }
}

/// 57 · Three new variants of one part for one lane (chords, backing or melody). Each variant
/// is applied to that part and lane only, and checked: every note outside the part, and every
/// other lane inside it, sounds exactly as before.
public enum PartRegeneration {
    public static let maxVariants = 3

    public struct Variant: Sendable {
        public var label: String
        /// The plan's short name for the variant.
        public var name: String
        public var project: Project
        public var rows: [String]
    }

    public struct Result: Sendable {
        public var variants: [Variant]
        public var sectionID: UUID
        public var partIndex: Int
        public var role: PartRole
        /// The track the lane writes to (chords: 0; melody: the melody track), nil for the backing.
        public var track: Int?
    }

    /// The melody track the part's melody lives on: the chosen one, else the first melody track
    /// that plays in the part, else the first melody track. Nil when the song has none.
    static func melodyTrack(_ project: Project, preferred: UUID?, section: Section) -> Int? {
        if let preferred, let index = project.tracks.firstIndex(where: { $0.id == preferred }), project.tracks[index].role == .melody { return index }
        let melodies = project.tracks.indices.filter { project.tracks[$0].role == .melody }
        return melodies.first { !(Arrangement.materialize(project, track: project.tracks[$0], section: section).notes ?? []).isEmpty } ?? melodies.first
    }

    static func bars(of section: Section) -> ClosedRange<Int> {
        (section.start / barTicks)...((section.start + section.length) / barTicks - 1)
    }

    /// Chord steps as slots: unknown symbols hold the previous chord, chords outside the song's
    /// scale move into it. Each fix is listed.
    static func chordSlots(_ steps: [BackingPlan.ChordStep], part: String, project: Project, repairs: inout [String]) -> [BackingEditor.ChordSlot] {
        var slots: [BackingEditor.ChordSlot] = []
        for step in steps.prefix(64) {
            let beats = min(64, max(1, step.beats))
            if var chord = try? Chord.parse(step.symbol) {
                if project.scale != nil, !ScaleFit.contains(chord, in: project) {
                    let fixed = ScaleChords.nearest(chord, in: project)
                    repairs.append(String(format: NSLocalizedString("%@ is outside the scale and became %@.", comment: "AI repair"), step.symbol, fixed.symbol))
                    chord = fixed
                }
                slots.append(.init(chord, beats: beats))
            } else if let previous = slots.last {
                slots.append(.init(previous.chord, beats: beats))
                repairs.append(String(format: NSLocalizedString("%@: the chord %@ was not understood and holds the previous chord.", comment: "AI repair"), part, step.symbol))
            } else {
                repairs.append(String(format: NSLocalizedString("%@: the chord %@ was not understood.", comment: "AI repair"), part, step.symbol))
            }
        }
        return slots
    }

    /// One variant applied to the part's lane. Returns the preview rows, or nil when the variant
    /// had nothing usable for the lane.
    static func apply(_ variant: PartVariantsTask.Plan.Variant, role: PartRole, section: Section, track: Int?, seed: UInt64,
                      to project: inout Project, repairs: inout [String]) throws -> [String]? {
        switch role {
        case .chords:
            let slots = chordSlots(variant.chords, part: section.name, project: project, repairs: &repairs)
            guard !slots.isEmpty else { return nil }
            let beats = BackingEditor.beats(slots), wanted = section.length / barTicks * 4
            if beats > wanted || wanted % max(1, beats) != 0 { repairs.append(String(format: NSLocalizedString("%@: the chords were cut at the end of the part.", comment: "AI repair"), section.name)) }
            try BackingEditor.writeChords(slots, sectionID: section.id, fill: true, in: &project)
            return [String(format: NSLocalizedString("Chords: %@", comment: "Part variants"), slots.prefix(8).map(\.chord.symbol).joined(separator: " "))]
        case .backing:
            var parts: [String] = []
            if let preset = BeatPreset.preset(variant.rhythm) {
                if BackingEditor.hasHandMadeDrums(project, sectionID: section.id) {
                    repairs.append(String(format: NSLocalizedString("%@: your own drums were kept.", comment: "AI repair"), section.name))
                } else if project.tracks[1].locked == true {
                    repairs.append(NSLocalizedString("The drums track is locked, so the drums stay as they are.", comment: "AI repair"))
                } else {
                    try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id), in: &project)
                    parts.append(NSLocalizedString(preset.title, comment: "Beat"))
                }
            } else if variant.rhythm != "none" {
                repairs.append(String(format: NSLocalizedString("Unknown beat \"%@\": the drums stay as they are.", comment: "AI repair"), variant.rhythm))
            }
            if let character = PartVariator.Character(rawValue: variant.drums), project.tracks[1].locked != true {
                var drums = Arrangement.materialize(project, track: project.tracks[1], section: section)
                if !drums.drums.isEmpty {
                    let template = BackingEditor.hasHandMadeDrums(project, sectionID: section.id) ? nil : project.sections.first { $0.id == section.id }?.backing?.rhythm
                    drums = PartVariator.variant(drums, role: .drums, character: character, boldness: 0.7, seed: seed)
                    drums.template = template
                    BeatMachine.place(drums, on: 1, section: section, in: &project)
                    parts.append(NSLocalizedString(character.title, comment: "Part variation"))
                }
            } else if variant.drums != "none" && PartVariator.Character(rawValue: variant.drums) == nil {
                repairs.append(String(format: NSLocalizedString("Unknown drum variation \"%@\" was left out.", comment: "AI repair"), variant.drums))
            }
            let texture = ChordTexture(rawValue: variant.texture), bass = BassStyle(rawValue: variant.bass), energy = SectionEnergy(rawValue: variant.energy)
            if texture == nil { repairs.append(String(format: NSLocalizedString("Unknown texture \"%@\" was left out.", comment: "AI repair"), variant.texture)) }
            if bass == nil { repairs.append(String(format: NSLocalizedString("Unknown bass style \"%@\" was left out.", comment: "AI repair"), variant.bass)) }
            if energy == nil { repairs.append(String(format: NSLocalizedString("Unknown energy \"%@\" was left out.", comment: "AI repair"), variant.energy)) }
            // A new bass track would play under every part, so a song without one keeps it that way.
            let hasBass = project.tracks.contains { $0.role == .bass }
            if bass != nil && !hasBass { repairs.append(NSLocalizedString("The song has no bass track, so the bass style was left out.", comment: "AI repair")) }
            if texture != nil || energy != nil || (bass != nil && hasBass) {
                try BackingEditor.update([section.id], in: &project) { backing in
                    if let texture { backing.texture = texture == .sustain ? nil : texture }
                    if let bass, hasBass { backing.bass = bass }
                    if let energy { backing.energy = energy == .normal ? nil : energy }
                }
            }
            if let bass, hasBass { parts.append(NSLocalizedString(bass.title, comment: "Bass style")) }
            if let texture { parts.append(NSLocalizedString(texture.title, comment: "Texture")) }
            if let energy { parts.append(NSLocalizedString(energy.title, comment: "Energy")) }
            guard !parts.isEmpty else { return nil }
            return [parts.joined(separator: " · ")]
        case .melody:
            guard let track else { return nil }
            let window = bars(of: section)
            let parsed = MelodyWriting.parse(variant.melody, bars: window, project: project, loop: true)
            repairs += parsed.repairs
            guard !parsed.notes.isEmpty else { return nil }
            MelodyWriting.write(parsed.notes, track: track, bars: window, in: &project)
            return [String(format: NSLocalizedString("%d notes · %@", comment: "Melody preview"), parsed.notes.count, MelodyWriting.title(window))]
        }
    }

    /// True when the candidate differs from the base only in the part's lane: every note outside
    /// the part, every other lane inside it, the form and the other parts' settings are the same.
    public static func untouched(base: Project, candidate: Project, partIndex: Int, role: PartRole, track: Int?) -> Bool {
        guard base.sections.indices.contains(partIndex), base.sections.count == candidate.sections.count, base.length == candidate.length else { return false }
        for (index, pair) in zip(base.sections, candidate.sections).enumerated() {
            let (a, b) = pair
            guard a.id == b.id, a.start == b.start, a.length == b.length, a.transition == b.transition, a.transpose == b.transpose, a.name == b.name else { return false }
            if index != partIndex || role != .backing { guard a.backing == b.backing else { return false } }
        }
        let section = base.sections[partIndex]
        let start = section.start, end = section.start + section.length
        if start > 0, Compiler.written(base, range: 0..<start) != Compiler.written(candidate, range: 0..<start) { return false }
        if end < base.length, Compiler.written(base, range: end..<base.length) != Compiler.written(candidate, range: end..<candidate.length) { return false }
        let bass = base.tracks.firstIndex { $0.role == .bass }
        var changing: Set<Int>
        switch role {
        case .chords: changing = [0]
        case .backing: changing = [0, 1]
        case .melody: changing = []
        }
        if role != .melody, let bass { changing.insert(bass) }
        if role == .melody, let track { changing.insert(track) }
        let inside = { (project: Project) in Compiler.written(project, range: start..<end).filter { !changing.contains($0.track) } }
        guard inside(base) == inside(candidate) else { return false }
        if role != .chords {
            let chords = { (project: Project) in Arrangement.harmony(project, section: section).map { "\($0.tick) \($0.duration) \($0.chord.symbol)" } }
            guard chords(base) == chords(candidate) else { return false }
        }
        return true
    }

    /// Checks a plan and builds up to three candidates, each touching only the part's lane.
    public static func candidates(_ plan: PartVariantsTask.Plan, input: PartVariantsTask.Input) throws -> ClaudeTaskResult<Result> {
        let project = input.project
        try project.validate()
        guard project.sections.indices.contains(input.partIndex) else { throw GeneratorError.outsideSong }
        let section = project.sections[input.partIndex]
        if input.role == .chords, project.tracks[0].locked == true { throw BackingEditor.BackingError.harmonyLocked }
        var repairs: [String] = []
        if plan.variants.count > maxVariants { repairs.append(String(format: NSLocalizedString("Only the first %d variants were used.", comment: "AI repair"), maxVariants)) }
        var base = project
        var track: Int? = input.role == .chords ? 0 : nil
        if input.role == .melody {
            if let index = melodyTrack(project, preferred: input.melodyTrackID, section: section) {
                guard project.tracks[index].locked != true else { throw GeneratorError.melodyLocked }
                track = index
            } else {
                track = try MelodyWriting.target(nil, name: NSLocalizedString("Melody (AI)", comment: "Track name"), in: &base, repairs: &repairs)
            }
        }
        var variants: [Variant] = []
        for (index, variant) in plan.variants.prefix(maxVariants).enumerated() {
            let label = ClipVariants.label(index)
            var candidate = base
            var variantRepairs: [String] = []
            guard let rows = try apply(variant, role: input.role, section: section, track: track, seed: UInt64(index + 1 + max(0, input.variation) * 7),
                                       to: &candidate, repairs: &variantRepairs) else {
                repairs += variantRepairs
                repairs.append(String(format: NSLocalizedString("Variant %@ had nothing for this lane and was left out.", comment: "AI repair"), label)); continue
            }
            repairs += variantRepairs
            candidate.removeUnusedPatterns()
            try candidate.validate()
            guard untouched(base: project, candidate: candidate, partIndex: input.partIndex, role: input.role, track: track) else {
                repairs.append(String(format: NSLocalizedString("Variant %@ would change music outside this part and was left out.", comment: "AI repair"), label)); continue
            }
            let name = variant.label.trimmingCharacters(in: .whitespacesAndNewlines)
            variants.append(Variant(label: label, name: String(name.prefix(40)), project: candidate, rows: (name.isEmpty ? [] : [String(name.prefix(40))]) + rows))
        }
        guard !variants.isEmpty else { throw GeneratorError.emptyAnswer }
        return ClaudeTaskResult(output: Result(variants: variants, sectionID: section.id, partIndex: input.partIndex, role: input.role, track: track),
                                explanation: plan.explanation, repairs: MelodyWriting.unique(repairs), baseRevision: project.revision)
    }

    /// True when all variants can be kept on the part's clip as A/B/C clip variants.
    public static func canKeepAll(_ result: Result) -> Bool { result.role != .backing && result.track != nil && result.variants.count >= 2 }

    /// The first variant applied, with the part as it was and the other variants kept as clip
    /// variants of the same clip (switch between them on the Grid later).
    public static func keepAll(_ result: Result, base: Project) throws -> Project {
        guard canKeepAll(result), let track = result.track, let first = result.variants.first,
              let section = base.sections.first(where: { $0.id == result.sectionID }) else { throw MusicError.limit }
        func partClip(_ project: Project) -> Clip? {
            guard project.tracks.indices.contains(track) else { return nil }
            return project.tracks[track].clips.first { $0.start == section.start && $0.length == section.length && $0.sourceAssetID == nil }
        }
        var project = first.project
        guard let clip = partClip(project), let clipIndex = project.tracks[track].clips.firstIndex(where: { $0.id == clip.id }) else { throw MusicError.limit }
        var alternates: [UUID] = []
        if base.tracks.indices.contains(track) {
            var original = Arrangement.materialize(base, track: base.tracks[track], section: section)
            if !original.chords.isEmpty || !(original.notes ?? []).isEmpty {
                original.id = UUID(); original.drums = []; original.drumTakes = nil
                original.chords = original.chords.map { var copy = $0; copy.id = UUID(); return copy }
                project.patterns.append(original); alternates.append(original.id)
            }
        }
        for variant in result.variants.dropFirst() {
            guard let other = partClip(variant.project), var pattern = variant.project.patterns.first(where: { $0.id == other.patternID }) else { continue }
            pattern.id = UUID()
            pattern.chords = pattern.chords.map { var copy = $0; copy.id = UUID(); return copy }
            pattern.notes = pattern.notes.map { $0.map { var copy = $0; copy.id = UUID(); return copy } }
            project.patterns.append(pattern); alternates.append(pattern.id)
        }
        guard !alternates.isEmpty else { throw MusicError.limit }
        project.tracks[track].clips[clipIndex].variants = Array(alternates.prefix(ClipVariants.maximum - 1))
        project.removeUnusedPatterns()
        try project.validate()
        return project
    }

    // MARK: Offline variants

    /// A chord's harmonic function in the song's key: 0 tonic, 1 subdominant, 2 dominant, 3 other.
    static func function(_ chord: Chord, key: Int) -> Int {
        switch ((chord.root - key) % 12 + 12) % 12 {
        case 0, 3, 4, 8, 9: 0
        case 2, 5: 1
        case 7, 10, 11: 2
        default: 3
        }
    }

    /// A chord for a degree of the key (0…6), moved into the scale when the song has one.
    static func chord(degree: Int, project: Project) -> Chord {
        let chord = SongFormBrief.diatonic(keyRoot: project.keyRoot, minor: project.minor)[((degree % 7) + 7) % 7]
        return project.scale != nil ? ScaleChords.nearest(chord, in: project) : chord
    }

    static func steps(_ slots: [BackingEditor.ChordSlot]) -> [BackingPlan.ChordStep] {
        slots.map { BackingPlan.ChordStep(symbol: ClaudeBacking.symbol($0.chord), beats: $0.beats) }
    }

    /// Three chord progressions that keep the first and last chord's function: same-function
    /// substitutes in the middle, colour chords (sevenths, suspensions), and a new middle.
    static func chordVariants(_ project: Project, section: Section, variation: Int) -> [(String, [BackingPlan.ChordStep])] {
        let current = BackingEditor.chordSlots(project, sectionID: section.id)
        let palette = ScaleChords.palette(project)
        let triads = palette.filter { $0.quality == .major || $0.quality == .minor }
        let key = project.keyRoot
        let role = RulesBackingComposer.role(of: section.name)
        let roles: [RulesBackingComposer.Role] = [.verse, .chorus, .bridge].filter { $0 != role } + [role]
        var random = SeededRandom(seed: UInt64(17 + max(0, variation)))
        let partBeats = section.length / barTicks * 4
        var source = current
        if source.count < 3 {
            // Too few chords to vary: a four-chord frame from the part's role, starting on its chord.
            let beats = max(2, partBeats / 4)
            var frame = RulesBackingComposer.degrees(role, minor: project.minor).map { BackingEditor.ChordSlot(chord(degree: $0, project: project), beats: beats) }
            while frame.count < 4 { frame.append(frame[frame.count % max(1, frame.count)]) }
            if let first = current.first { frame[0] = .init(first.chord, beats: beats) }
            if current.count == 2, let last = current.last { frame[3] = .init(last.chord, beats: beats) }
            source = Array(frame.prefix(4))
        }
        let interior = source.count >= 3 ? Array(1..<(source.count - 1)) : []
        // A: the same functions, other chords.
        var same = source
        for index in interior {
            let wanted = function(source[index].chord, key: key)
            let options = triads.filter { function($0, key: key) == wanted && $0.root != source[index].chord.root }
            if !options.isEmpty { same[index] = .init(options[Int(random.next() % UInt64(options.count))], beats: source[index].beats) }
        }
        // B: colour on every chord where the scale allows it.
        let colours: [Quality] = [.m7, .maj7, .seventh, .sus2, .sus4]
        let coloured = source.enumerated().map { index, slot -> BackingEditor.ChordSlot in
            let shifted = colours.indices.map { colours[($0 + index + max(0, variation)) % colours.count] }
            let options = shifted.compactMap { quality in palette.first { $0.root == slot.chord.root && $0.quality == quality } }
            return options.first.map { .init($0, beats: slot.beats) } ?? slot
        }
        // C: a new middle from another part's progression.
        let other = roles[max(0, variation) % roles.count]
        let degrees = RulesBackingComposer.degrees(other, minor: project.minor)
        var middle = source
        for (offset, index) in interior.enumerated() { middle[index] = .init(chord(degree: degrees[(offset + 1) % degrees.count], project: project), beats: source[index].beats) }
        return [("Same functions", steps(same)), ("Colour chords", steps(coloured)), ("New middle", steps(middle))]
    }

    /// Three backings from the templates: the part's own style moved on, and two neighbouring styles.
    static func backingVariants(_ project: Project, section: Section, variation: Int) -> [PartVariantsTask.Plan.Variant] {
        let own = section.backing?.rhythm.flatMap(BeatPreset.preset)?.genre ?? PhraseBacking.songGenre(project)
        let ring: [BeatPreset.Genre] = [.acoustic, .lofi, .pop, .funk, .house, .rnb, .world, .jazz, .rock, .synthwave]
        let start = ring.firstIndex(of: own) ?? 0
        let genres = [own, ring[(start + 1 + max(0, variation)) % ring.count], ring[(start + 2 + max(0, variation)) % ring.count]]
        let current = section.backing?.resolvedEnergy ?? .normal
        let energies: [SectionEnergy] = [current == .dense ? .normal : .dense, current, .calm]
        let handMade = BackingEditor.hasHandMadeDrums(project, sectionID: section.id)
        let drums = ["busier", "ghostNotes", "simpler"]
        return genres.enumerated().map { index, genre in
            let (texture, bass) = RulesBackingComposer.defaults(for: genre)
            let beat = RulesBackingComposer.rhythm(for: genre, bpm: project.bpm, variation: max(0, variation) + (index == 0 ? 1 : 0), kit: HandDrums.kit(of: project))
            return PartVariantsTask.Plan.Variant(label: NSLocalizedString(genre.title, comment: "Genre"), chords: [], rhythm: handMade ? "none" : beat?.id ?? "none",
                                                 bass: bass.rawValue, texture: texture.rawValue, energy: energies[index].rawValue,
                                                 drums: handMade ? drums[(index + max(0, variation)) % drums.count] : "none", melody: [])
        }
    }

    /// Three melodies for the part: the part's melody busier (PartVariator), moved up the scale
    /// (MotifEngine), and a fresh line over the chords; three fresh lines when the part has none.
    static func melodyVariants(_ project: Project, section: Section, track: Int?, variation: Int) -> [(String, [MelodyBarLine])] {
        let window = bars(of: section)
        let chords = MelodyWriting.chords(project, bars: window)
        let length = section.length
        let seed = UInt64(1 + max(0, variation) * 3)
        let notes = track.map { MelodyWriting.notes(project, track: $0, bars: window) } ?? []
        guard !notes.isEmpty else {
            return [("Calm", 0.3), ("Flowing", 0.5), ("Rhythmic", 0.8)].enumerated().map { index, pick in
                (pick.0, MelodyWriting.lines(MelodySketcher.inScale(chords: chords, length: length, project: project, density: pick.1, seed: seed &+ UInt64(index)), bars: window))
            }
        }
        let busier = PartVariator.variant(Pattern(length: length, notes: notes), role: .melody, character: .busier, boldness: 0.8, seed: seed).notes ?? notes
        let motif = Motif(id: "A", notes: notes, length: length)
        let raised = MotifEngine.render(motif, transform: .sequence, steps: 2 + max(0, variation) % 2, bars: window.count, chords: chords, project: project)
        let fresh = MelodySketcher.inScale(chords: chords, length: length, project: project, density: 0.5, seed: seed &+ 5)
        return [("Busier", MelodyWriting.lines(busier, bars: window)), ("Higher", MelodyWriting.lines(raised, bars: window)), ("New line", MelodyWriting.lines(fresh, bars: window))]
    }

    /// The rules' plan for the input's lane.
    public static func offlinePlan(_ input: PartVariantsTask.Input) -> PartVariantsTask.Plan? {
        let project = input.project
        guard project.sections.indices.contains(input.partIndex) else { return nil }
        let section = project.sections[input.partIndex]
        let backing = section.backing ?? SectionBacking()
        let keep = (rhythm: "none", bass: (backing.bass ?? .held).rawValue, texture: backing.resolvedTexture.rawValue, energy: backing.resolvedEnergy.rawValue)
        let variants: [PartVariantsTask.Plan.Variant]
        switch input.role {
        case .chords:
            variants = chordVariants(project, section: section, variation: input.variation).map {
                .init(label: NSLocalizedString($0.0, comment: "Part variants"), chords: $0.1, rhythm: keep.rhythm, bass: keep.bass, texture: keep.texture, energy: keep.energy, drums: "none", melody: [])
            }
        case .backing:
            variants = backingVariants(project, section: section, variation: input.variation)
        case .melody:
            let track = melodyTrack(project, preferred: input.melodyTrackID, section: section)
            variants = melodyVariants(project, section: section, track: track, variation: input.variation).map {
                .init(label: NSLocalizedString($0.0, comment: "Part variants"), chords: [], rhythm: keep.rhythm, bass: keep.bass, texture: keep.texture, energy: keep.energy, drums: "none", melody: $0.1)
            }
        }
        let explanation = String(format: NSLocalizedString("Three new versions of the %@ in %@; the rest of the song stays as it is.", comment: "Part variants"),
                                 NSLocalizedString(input.role.title.lowercased(), comment: "Part lane"), section.name)
        return PartVariantsTask.Plan(explanation: explanation, variants: variants)
    }

    /// The user turn for both part-variant tasks; melody notes only when `notes` is allowed.
    static func content(_ input: PartVariantsTask.Input, notes: Bool) throws -> [ClaudeContent] {
        let project = input.project
        guard project.sections.indices.contains(input.partIndex) else { throw GeneratorError.outsideSong }
        let section = project.sections[input.partIndex]
        let window = bars(of: section)
        var lines = [ClaudePipeline.header(task: "new variants of one part", language: input.language, variation: input.variation)]
        lines.append("Part \(input.partIndex + 1) (\(section.name), \(MelodyWriting.span(window))): write three new variants of its \(input.role.rawValue) only.")
        switch input.role {
        case .chords: lines.append("Fill chords; use the part's current rhythm, bass, texture and energy for the other fields, drums none, melody [].")
        case .backing: lines.append("Fill rhythm, bass, texture, energy and drums; chords [] and melody [] (the chords stay).")
        case .melody: lines.append("Fill melody with one line per bar of this part; chords [], rhythm none, drums none, the part's bass, texture and energy.")
        }
        let detail: SongDigest.Detail = notes ? [.harmony, .backing, .notes] : [.harmony, .backing]
        lines.append(SongDigest.text(project, focus: .parts([input.partIndex]), detail: detail))
        if let style = input.styleMemory, !style.isEmpty { lines.append("Musician usually: " + String(style.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }
}

/// 57 · New variants of one part's chords or backing as a task (music only).
public enum PartVariantsTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        /// The part (0-based).
        public var partIndex: Int
        public var role: PartRole
        /// The melody track for the melody lane (nil = the part's melody track, or a new one).
        public var melodyTrackID: UUID?
        public var language: String
        public var variation: Int
        public var styleMemory: String?
        public init(project: Project, partIndex: Int, role: PartRole, melodyTrackID: UUID? = nil, language: String = "en", variation: Int = 0, styleMemory: String? = nil) {
            self.project = project; self.partIndex = partIndex; self.role = role; self.melodyTrackID = melodyTrackID
            self.language = language; self.variation = variation; self.styleMemory = styleMemory
        }
    }
    public struct Plan: Codable, Equatable, Sendable {
        public struct Variant: Codable, Equatable, Sendable {
            public var label: String
            public var chords: [BackingPlan.ChordStep]
            public var rhythm: String
            public var bass: String
            public var texture: String
            public var energy: String
            /// A variation of the part's own drums (`PartVariator.Character`) or "none".
            public var drums: String
            public var melody: [MelodyBarLine]
            public init(label: String, chords: [BackingPlan.ChordStep], rhythm: String, bass: String, texture: String, energy: String, drums: String, melody: [MelodyBarLine]) {
                self.label = label; self.chords = chords; self.rhythm = rhythm; self.bass = bass; self.texture = texture; self.energy = energy; self.drums = drums; self.melody = melody
            }
        }
        public var explanation: String
        public var variants: [Variant]
        public init(explanation: String, variants: [Variant]) { self.explanation = explanation; self.variants = variants }
    }
    public typealias Output = PartRegeneration.Result

    public static let profile = ClaudeTaskProfile(id: "part-variants", tier: .heavy, maxTokens: 6000, scopes: [.music])

    public static let instructions = """
    TASK: NEW VARIANTS OF ONE PART
    Write three clearly different variants (A, B, C) of one part, for the lane named in the request: chords, backing \
    or melody. The app uses only that lane's fields; everything else in the song stays exactly as it is.
    - chords: steps {symbol, beats}; beats add up to the part's bars × 4 (a shorter list repeats). Keep the function \
    of the first and last chord (tonic, subdominant, dominant) so the part still connects; vary the middle.
    - backing: rhythm id (none keeps the drums), bass, texture, energy, and drums: a variation of the part's own drums \
    (none, ghostNotes, fill, simpler, busier, swing).
    - melody: one note line per bar; bar is the song bar counted from 1 and inside the part. Keep the song's scale and \
    follow the part's chords.
    - When the song has a scale, keep chords and notes inside it.
    - label: a one- or two-word name for each variant. explanation: one short sentence.
    """

    public static var schema: JSONValue {
        let chord = Schema.object(["symbol": Schema.string("Chord symbol such as Am, F#m7, Bbmaj7, Dsus4"), "beats": Schema.int("Length in beats; 4 beats = 1 bar")])
        let variant = Schema.object([
            "label": Schema.string("One or two words"),
            "chords": Schema.array(chord),
            "rhythm": Schema.oneOf(BeatPreset.library.map(\.id) + ["none"]),
            "bass": Schema.oneOf(BassStyle.allCases.map(\.rawValue)),
            "texture": Schema.oneOf(ChordTexture.allCases.map(\.rawValue)),
            "energy": Schema.oneOf(SectionEnergy.allCases.map(\.rawValue)),
            "drums": Schema.oneOf(["none"] + PartVariator.Character.allCases.map(\.rawValue)),
            "melody": Schema.array(MelodyBarLine.schema),
        ])
        return Schema.object(["explanation": Schema.string("One short sentence in the musician's language"), "variants": Schema.array(variant)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] { try PartRegeneration.content(input, notes: false) }
    public static func offlinePlan(_ input: Input) -> Plan? { PartRegeneration.offlinePlan(input) }
    public static func fixturePlan(_ input: Input) -> Plan {
        var fixed = input
        fixed.variation = 0
        var plan = PartRegeneration.offlinePlan(fixed) ?? Plan(explanation: "", variants: [])
        plan.explanation = "Fixture: three versions of this part."
        return plan
    }
    public static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output> { try PartRegeneration.candidates(plan, input: input) }
}

/// 57 · New variants of one part's melody: the same task, allowed to send the melody's notes.
public enum PartMelodyVariantsTask: ClaudeTask {
    public typealias Input = PartVariantsTask.Input
    public typealias Plan = PartVariantsTask.Plan
    public typealias Output = PartVariantsTask.Output
    public static let profile = ClaudeTaskProfile(id: "part-variants-melody", tier: .heavy, maxTokens: 6000, scopes: [.music, .notes])
    public static var instructions: String { PartVariantsTask.instructions }
    public static var schema: JSONValue { PartVariantsTask.schema }
    public static func content(_ input: Input) throws -> [ClaudeContent] { try PartRegeneration.content(input, notes: true) }
    public static func offlinePlan(_ input: Input) -> Plan? { PartVariantsTask.offlinePlan(input) }
    public static func fixturePlan(_ input: Input) -> Plan { PartVariantsTask.fixturePlan(input) }
    public static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output> { try PartVariantsTask.result(plan, input: input) }
}
