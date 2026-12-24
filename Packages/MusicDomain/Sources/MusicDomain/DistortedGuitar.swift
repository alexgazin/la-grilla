import Foundation

// MARK: - 73 · A distorted guitar plays like one (the musician's feedback on rock songs)
//
// "Guitar with distortion is hard to recognise: the tone and the overdrive come out vague." Full three- and
// four-note chords through a heavily distorted guitar turn to mud, and a clean-guitar comping (GuitarSet) played on
// an overdrive sound is not what a rock guitarist does. A distorted rhythm guitar plays power chords (root, fifth
// and octave, low on the neck), palm-muted chugs between open hits, and lets the chord ring where the part opens up.
//
// Like `GuitarPhrases` it writes its notes on the "Rhythm guitar" track (a copy of the chord track's sound) and
// rests the chord track in those parts, so the chords as written, the derived bass and every editor keep working.
// 74 · Each part draws its riff from a bank of rhythm figures by (seed, part, kind, energy); bars repeat or change, a fill
// turns the phrase around, and the accents are humanised. Seed 0 plays the original riffs. Deterministic: the same song and
// seed play the same riff.
public enum DistortedGuitar {
    /// The catalog ids that play a distorted guitar.
    public static let sounds: Set<String> = ["electric-overdrive"]
    /// 80 · What its riffs are heard on: the overdrive itself or the recorded power chords of every amplifier.
    static let riffSounds: Set<String> = sounds.union(Voice.allCases.flatMap { [$0.open, $0.palm] })

    /// 80 · The amplifier and the tuning a style is played with. `.crunch`: classic and hard rock, an open valve amp. `.highgain`:
    /// metal, punk and grunge. `.low`: nu metal, alternative metal and metalcore, the high-gain amp on a seven-string in B with
    /// syncopated riffs and half-time breakdowns.
    public enum Voice: String, Sendable, CaseIterable {
        case crunch, highgain, low
        var open: String { self == .crunch ? "electric-crunch-open" : powerOpen }
        var palm: String { self == .crunch ? "electric-crunch-palm" : powerPalm }
        /// The lowest root the sampled chords play: E1, or the seven-string's B0.
        var lowest: Int { self == .low ? 23 : 28 }
    }

    /// The voice the words ask for; a rock song that names nothing heavier is crunch.
    public static func voice(for words: String) -> Voice {
        switch StyleBand.band(for: words)?.id {
        case "nu-metal": return .low
        case "metal", "symphonic-metal", "punk", "ska-punk", "grunge", "metal-ballad": return .highgain
        default: break
        }
        let list = RulesBackingComposer.positiveGenreWords(words)
        // 84: so does "high gain", «хай-гейн».
        if zip(list, list.dropFirst()).contains(where: { ["high", "hi", "хай"].contains($0) && ($1.hasPrefix("gain") || $1.hasPrefix("гейн")) }) { return .highgain }
        return list.contains { word in ["metal", "метал", "hardcore", "хардкор", "heavy", "тяжел", "industrial", "индастриал", "highgain", "хайгейн"].contains { word.hasPrefix($0) } } ? .highgain : .crunch
    }

    /// True when the chord track of the song plays a distorted guitar this player can write for.
    public static func plays(_ project: Project) -> Bool {
        guard let harmony = project.tracks.first(where: { $0.role == .harmony }) else { return false }
        return harmony.studioSound.map { sounds.contains($0) } ?? false
    }

    /// A riff pattern: a hit's sixteenth in the bar, its length in sixteenths, whether it rings (open) or is palm-muted,
    /// and which tone it plays: 0 the power chord (root and fifth, the octave too when open), 1 the fifth alone, 2 the
    /// octave alone. Nothing but the chord's root, its fifth and its octave is ever played, so every hit stays in the key.
    struct Hit: Equatable { var slot: Int; var length: Double; var open: Bool; var degree = 0 }

    /// A figure written as words: "0o2 2m1 4m1f 6m1u" is a hit on sixteenth 0 (open, 2 long), a muted one on 2 (1 long), a
    /// muted fifth on 4 (`f`) and a muted octave on 6 (`u`).
    static func figure(_ text: String) -> [Hit] {
        text.split(separator: " ").compactMap { token -> Hit? in
            var chars = Array(token)
            var degree = 0
            if chars.last == "f" { degree = 1; chars.removeLast() } else if chars.last == "u" { degree = 2; chars.removeLast() }
            let word = String(chars)
            guard let split = word.firstIndex(where: { $0 == "o" || $0 == "m" }), let slot = Int(word[..<split]),
                  let length = Double(word[word.index(after: split)...]) else { return nil }
            return Hit(slot: slot, length: length, open: word[split] == "o", degree: degree)
        }
    }

    enum Riff: Equatable, CaseIterable {
        /// Palm-muted eighths with an open hit on beats 1 and 3.
        case chug
        /// Open power chords on the beats and the pushes before them (a chorus).
        case drive
        /// One chord ringing per half bar (an intro, a calm part, an outro).
        case sustain
        /// A half-bar of chugs and a half-bar of rings (the lift before a chorus).
        case lift

        /// The bank of rhythm figures of this kind; the first is the one every earlier build played.
        var figures: [[Hit]] { Self.bank[self] ?? [] }

        var hits: [Hit] { figures[0] }

        private static let bank: [Riff: [[Hit]]] = [
            // eighth chug (the original), 16th chug with ghost rests, gallop, syncopated 3+3+2, off-beat stabs, octave
            // bounce, pedal-point chug with a lift on beat 4, half-time heavy hits, a 16th run
            .chug: [
                "0o2 2m1 4m1 6m1 8o2 10m1 12m1 14m1",
                "0o2 2m1 3m1 4m1 6m1 8o2 10m1 11m1 12m1 14m1 15m1",
                "0o2 2m1 3m1 4m1 6m1 7m1 8o2 10m1 11m1 12m1 14m1 15m1",
                "0o2 3m1 6o1.8 8o2 11m1 14o1.8",
                "0o2 2m1 4m1 6o1.8 8o2 10m1 12m1 14o1.8",
                "0o2 2m1 4m1u 6m1 8o2 10m1 12m1u 14m1",
                "0o2 2m1 4m1 6m1 8o2 10m1 11m1 12o3.6",
                "0o3 4m1 6m1 8o3 12m1 14m1",
                "0o2 2m1 4m1 6m1 7m1 8o2 10m1 12m1 13m1 14m1",
            ].map(figure),
            .drive: [
                "0o3.6 4o3.6 8o1.8 10o1.8 12o3.6",
                "0o3.6 6o1.8 8o3.6 14o1.8",
                "0o3 3o1.8 6o1.8 8o3 11o1.8 14o1.8",
                "0o3.6 4o1.8 6m1 7m1 8o3.6 12o1.8 14m1 15m1",
                "0o7.6 8o3.6 12o3.6",
                "0o3.6 4o1.8 6m1u 8o3.6 12o1.8 14m1u",
                "0o3.6 6o1.8 8o1.8 10o1.8 12o3.6",
                "0o1.8 2m1 4o1.8 6m1 8o1.8 10m1 12o1.8 14m1",
                "0o3.6 4o3.6 8o3.6 12o1.8 14o1.8",
            ].map(figure),
            .sustain: [
                "0o7.6 8o7.6",
                "0o15.6",
                "0o3.6 4o3.6 8o7.6",
                "0o5.6 6o1.8 8o7.6",
                "0o7.6 8o3.6 12o3.6",
                "0o3.6 4m1 6m1 8o7.6",
                "0o7.6 8o5.6 14m1",
                "0o11.6 12o3.6",
                "0o7.6 8o3.6 12o3.6f",
            ].map(figure),
            .lift: [
                "0o2 2m1 4m1 6m1 8o1.8 10o1.8 12o3.6",
                "0o2 2m1 3m1 4m1 6m1 8o1.8 10o1.8 12o3.6",
                "0o3.6 4m1 6m1 8o1.8 10o1.8 12o1.8 14o1.8",
                "0o2 2m1 4m1 6m1 8m1 9m1 10m1 11m1 12o3.6",
                "0o2 3m1 6m1 8o1.8 11o1.8 12o3.6",
                "0o3.6 6m1 8o1.8 10m1 12o3.6",
                "0o2 2m1 4m1u 6m1 8o1.8 10o1.8 12o3.6",
                "0o7.6 8m1 10m1 12o3.6",
            ].map(figure),
        ]

        /// 80 · The low-tuned figures: syncopated bounce with rests, three-against-four cells, octave stabs, and breakdowns that
        /// leave the bar empty between hits.
        var lowFigures: [[Hit]] { Self.lowBank[self] ?? figures }

        private static let lowBank: [Riff: [[Hit]]] = [
            .chug: [
                "0o2 3m1 4m1 7o1.6 10m1 11m1 14o1.6",
                "0m1 1m1 3o1.6 6m1 7m1 8o2 11m1 12m1 14o1.6",
                "0o1.6 3m1 6o1.6 9m1 12o1.6 15m1",
                "0o2 4m1u 6m1 7m1 10o1.6 12m1u 14m1 15m1",
                "0m1 2m1 3m1 6o1.8 8m1 10m1 11m1 14o1.8",
                "0o1.6 2m1 3m1 5m1 6o1.6 8o1.6 11m1 13m1 14o1.6",
                "0o3 6m1 7m1 8o1.6 10o3 14m1 15m1",
                "0m1 1m1 2m1 4o1.6 7m1 8m1 10o1.6 12m1u 14o1.6",
            ].map(figure),
            .drive: [
                "0o3.6 6o1.6 8o3.6 14o1.6",
                "0o2.6 3o2.6 6o1.6 8o2.6 11o2.6 14o1.6",
                "0o5.6 6o3.6 10m1 11m1 12o3.6",
                "0o3.6 4m1 5m1 6o1.6 8o3.6 12m1 13m1 14o1.6",
                "0o7.6 8o2.6 11o2.6 14o1.6",
                "0o2.6 3m1 4o1.6 6o1.6 8o2.6 11m1 12o1.6 14o1.6",
                "0o3.6 6m1 7m1 8o3.6 12o1.6 14o1.6",
                "0o1.6 2o1.6 6o1.6 8o3.6 12o1.6 14m1 15m1",
            ].map(figure),
            // The breakdown: hits with silence around them.
            .lift: [
                "0o2 6m1 7m1 10o2",
                "0m1 1m1 2m1 6o3 12m1 13m1 14m1",
                "0o3 7m1 8o3 14m1 15m1",
                "0o1.6 3o1.6 6o1.6 10o3.6",
                "0m1 3m1 6m1 8o3.6 14m1 15m1",
                "0o2 4m1 5m1 8o2 11m1 14o1.6",
                "0o5.6 10m1 11m1 12m1 14o1.6",
                "0m1 1m1 4o1.6 8m1 9m1 12o3.6",
            ].map(figure),
        ]

        /// The fills that replace a bar every fourth or eighth bar (a turnaround).
        static let fills: [[Hit]] = [
            "0o2 2m1 4m1 6m1 8o2 10m1 11m1 12m1 13m1 14m1 15m1",
            "0o3.6 4o3.6 8o1.8 10o1.8 12o1.8 14o1.8",
            "0o3.6 4m1 6m1 8o1.8 10o1.8 12o3.6",
            "0o2 2m1 4m1 6m1 8m1 9m1 10m1 11m1 12o3.6",
        ].map(figure)
    }

    /// The riff a part plays: its energy and what kind of part it is decide.
    /// 80: a low-tuned style breaks down in its bridge.
    static func riff(kind: StyleHarmony.PartKind, energy: SectionEnergy, voice: Voice = .highgain) -> Riff {
        if voice == .low, kind == .bridge, energy != .calm { return .lift }
        return switch (kind, energy) {
        case (_, .calm), (.intro, _), (.outro, _): .sustain
        case (.prechorus, _): .lift
        case (.chorus, _), (_, .dense): .drive
        default: .chug
        }
    }

    /// A stable mix of numbers (no `Hashable`, which differs from run to run).
    static func mix(_ values: UInt64...) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for value in values {
            hash ^= value &+ 0x9e37_79b9_7f4a_7c15
            hash = (hash ^ (hash >> 29)) &* 0xbf58_476d_1ce4_e5b9
            hash = (hash ^ (hash >> 32)) &* 0x94d0_49bb_1331_11eb
        }
        return hash ^ (hash >> 31)
    }

    /// What one part plays: the figure, an alternative figure for the bars that change, which bars those are, and the
    /// fill every fourth or eighth bar. `Plan.legacy` is what every earlier build played.
    struct Plan: Equatable {
        var main: [Hit]
        var alt: [Hit]
        /// For the bars of a four-bar phrase: true plays `alt`.
        var layout: [Bool] = [false, false, false, false]
        var fill: [Hit]? = nil
        var fillEvery = 4
        /// Zero: the original fixed velocities; otherwise the seed of the humanising.
        var humanise: UInt64 = 0

        static func legacy(_ riff: Riff) -> Plan { Plan(main: riff.hits, alt: riff.hits) }

        /// The plan of part `index` of a song: every choice depends on the seed, the part, its kind and its energy.
        /// Seed 0 keeps the original riff.
        static func make(seed: UInt64, part index: Int, kind: StyleHarmony.PartKind, energy: SectionEnergy, riff: Riff, low: Bool = false) -> Plan {
            guard seed != 0 else { return .legacy(riff) }
            let kindCode: UInt64 = switch kind { case .intro: 1; case .verse: 2; case .prechorus: 3; case .chorus: 4; case .bridge: 5; case .outro: 6 }
            let energyCode: UInt64 = switch energy { case .calm: 0; case .normal: 1; case .dense: 2 }
            let base = mix(seed, UInt64(index), kindCode, energyCode)
            let figures = low ? riff.lowFigures : riff.figures
            let first = Int(base % UInt64(figures.count))
            let second = (first + 1 + Int(mix(base, 1) % UInt64(figures.count - 1))) % figures.count
            let layouts: [[Bool]] = [[false, false, false, false], [false, false, false, true], [false, true, false, true],
                                     [false, false, true, false], [false, true, false, false]]
            var plan = Plan(main: figures[first], alt: figures[second], layout: layouts[Int(mix(base, 2) % UInt64(layouts.count))])
            if riff != .sustain, mix(base, 3) % 4 != 0 { plan.fill = Riff.fills[Int(mix(base, 4) % UInt64(Riff.fills.count))] }
            plan.fillEvery = mix(base, 5) % 2 == 0 ? 4 : 8
            plan.humanise = mix(base, 6) | 1
            return plan
        }

        /// The figure of a bar of the part (bars counted from the part's start).
        func figure(bar: Int) -> [Hit] {
            if let fill, bar > 0, bar % fillEvery == fillEvery - 1 { return fill }
            return layout[bar % layout.count] ? alt : main
        }
    }

    /// One hit of a riff in ticks: its start, its length, whether it rings and its velocity.
    struct Played: Equatable { var tick: Int; var length: Int; var open: Bool; var velocity: Int; var degree = 0 }

    /// The hits of a riff over one chord of a part, inside [start, end). The chord's first hit is always open, so a
    /// chord that changes mid-bar rings in at once.
    static func hits(from start: Int, to end: Int, riff: Riff, plan: Plan? = nil) -> [Played] {
        let plan = plan ?? .legacy(riff)
        let step = barTicks / 16
        var hits: [(tick: Int, length: Double, open: Bool, degree: Int)] = []
        let firstBar = start / barTicks, lastBar = (end - 1) / barTicks
        for barIndex in firstBar...max(firstBar, lastBar) {
            for hit in plan.figure(bar: barIndex) {
                let tick = barIndex * barTicks + hit.slot * step
                if tick >= start && tick < end { hits.append((tick, hit.length, hit.open, hit.degree)) }
            }
        }
        if hits.first.map({ $0.tick > start }) ?? true { hits.insert((start, 3, true, 0), at: 0) } else if let first = hits.first, !first.open || first.degree != 0 { hits[0].open = true; hits[0].degree = 0 }
        var result: [Played] = []
        for (index, hit) in hits.enumerated() {
            let next = index + 1 < hits.count ? hits[index + 1].tick : end
            let wanted = Int((hit.length * Double(step)).rounded())
            // A ringing chord lets go a hair before the next hit; a muted one is short and dry.
            let length = max(1, min(wanted, next - hit.tick - (hit.open ? step / 8 : 0), end - hit.tick))
            let accent = hit.tick % barTicks == 0
            var velocity = hit.open ? (accent ? 108 : 100) : 82
            // Humanised but bounded: a few steps either way, so the level of the track stays where it was.
            if plan.humanise != 0 { velocity += Int(mix(plan.humanise, UInt64(hit.tick)) % 9) - 4 }
            result.append(Played(tick: hit.tick, length: length, open: hit.open, velocity: velocity, degree: hit.degree))
        }
        return result
    }

    /// The riff in ticks for one chord of a part: the notes the guitar plays inside [start, end), as three-note power
    /// chords (root, fifth, octave) on a guitar that plays one string at a time.
    static func notes(for chord: Chord, from start: Int, to end: Int, riff: Riff, plan: Plan? = nil) -> [NoteEvent] {
        // The root low on the neck: E2 (40) up to D#3 (51).
        let root = 40 + ((chord.root - 40) % 12 + 12) % 12
        let pitches = Chord.powerChord.map { root + $0 }
        var result: [NoteEvent] = []
        for hit in hits(from: start, to: end, riff: riff, plan: plan) {
            // A muted chug plays the root and the fifth only: the octave rings only when the chord opens.
            let chosen: [Int]
            switch hit.degree {
            case 1: chosen = [pitches[1]]
            case 2: chosen = [pitches[2]]
            default: chosen = hit.open ? pitches : Array(pitches.prefix(2))
            }
            for pitch in chosen { result.append(NoteEvent(tick: hit.tick, duration: hit.length, pitch: pitch, velocity: hit.velocity)) }
        }
        return result
    }

    /// The riff for the power-chord samples (`electric-power-open`, `electric-power-palm`): each recording is the whole
    /// power chord, so a hit is the root alone, low on the neck (E1 up to D#2, where the recordings are), and the open and
    /// the muted hits go to different instruments. A fifth is played where the recordings reach it; the octave stays on the root.
    static func sampledNotes(for chord: Chord, from start: Int, to end: Int, riff: Riff, plan: Plan? = nil, lowest: Int = 28) -> (open: [NoteEvent], muted: [NoteEvent]) {
        let root = lowest + ((chord.root - lowest) % 12 + 12) % 12
        var open: [NoteEvent] = [], muted: [NoteEvent] = []
        for hit in hits(from: start, to: end, riff: riff, plan: plan) {
            let pitch = hit.degree == 1 && root + 7 <= 39 ? root + 7 : root
            let note = NoteEvent(tick: hit.tick, duration: hit.length, pitch: pitch, velocity: hit.velocity)
            if hit.open { open.append(note) } else { muted.append(note) }
        }
        return (open, muted)
    }

    /// The recordings of power chords (Carbonthief, CC0): one note plays the whole chord.
    public static let powerOpen = "electric-power-open", powerPalm = "electric-power-palm"

    /// True when the power-chord recordings can play: 80, always when they are built into the app; else with their pack.
    public static func sampledPowerChords(installed packs: Set<String>) -> Bool {
        if [Voice.crunch, .highgain].allSatisfy({ InstrumentCatalog.entry($0.open)?.core != nil && InstrumentCatalog.entry($0.palm)?.core != nil }) { return true }
        guard let open = InstrumentCatalog.entry(powerOpen)?.full?.packID, let palm = InstrumentCatalog.entry(powerPalm)?.full?.packID else { return false }
        return packs.contains(open) && packs.contains(palm)
    }

    /// The name of the track the muted hits play on when the recordings are used.
    public static let palmTrackName = GuitarPhrases.trackName + " · palm"

    /// A track of its own for the riff, in the sound of the chord track (or the sound given), reusing the one an earlier
    /// pass added. Nil when the track limit is reached or the track is locked.
    private static func riffTrack(_ project: inout Project, name: String, like harmony: Int, sound: String? = nil) -> Int? {
        var target = project.tracks.firstIndex { $0.role == .melody && $0.name == name }
        if let index = target, project.tracks[index].locked == true { return nil }
        if target == nil {
            guard project.tracks.count < 8 else { return nil }
            var line = project.tracks[harmony]
            line.id = UUID(); line.role = .melody; line.name = name; line.clips = []
            line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
            line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
            if let sound { line.studioSound = sound; line.synth = nil }
            project.tracks.append(line)
            target = project.tracks.count - 1
        }
        return target
    }

    /// Writes the riffs for the parts `only` names (every part when nil) whose chord track plays a distorted guitar.
    /// Locked tracks and the parts where the chords rest are left alone. Returns the parts it wrote.
    /// `sampled`: the power-chord recordings play it (one note per hit, open and muted hits on two tracks); otherwise
    /// the overdriven guitar plays three-note power chords on one track.
    @discardableResult
    public static func perform(_ project: inout Project, seed: UInt64 = 0, only: Set<UUID>? = nil, sampled: Bool = false, voice: Voice = .highgain) -> [UUID] {
        guard plays(project), let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }),
              project.tracks[harmony].locked != true, project.tracks[harmony].instrumentPlugin == nil else { return [] }
        let harmonyID = project.tracks[harmony].id
        let sections = project.sections.filter { section in
            only?.contains(section.id) != false && !(section.backing?.restingTracks ?? []).contains(harmonyID)
        }
        guard !sections.isEmpty else { return [] }
        let sampled = sampled && InstrumentCatalog.entry(voice.open) != nil && InstrumentCatalog.entry(voice.palm) != nil
        let before = project.tracks.count
        guard let track = riffTrack(&project, name: GuitarPhrases.trackName, like: harmony, sound: sampled ? voice.open : nil) else { return [] }
        var palm: Int?
        if sampled {
            palm = riffTrack(&project, name: palmTrackName, like: harmony, sound: voice.palm)
            if palm == nil { project.tracks.removeLast(project.tracks.count - before); return [] }   // no room for both: leave the song as it is
        }
        project.removeUnusedPatterns()
        var written: [UUID] = []
        for (partIndex, section) in project.sections.enumerated() where sections.contains(where: { $0.id == section.id }) {
            guard project.patterns.count < 126 else { break }
            let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
            guard !chords.isEmpty else { continue }
            let kind = StyleHarmony.kind(of: section.name)
            let energy = section.backing?.resolvedEnergy ?? .normal
            let riff = Self.riff(kind: kind, energy: energy, voice: voice)
            let plan = Plan.make(seed: seed, part: partIndex, kind: kind, energy: energy, riff: riff, low: voice == .low)
            var events: [NoteEvent] = [], mutedEvents: [NoteEvent] = []
            for event in chords {
                let end = min(section.length, event.tick + event.duration)
                if sampled {
                    let split = sampledNotes(for: event.chord, from: event.tick, to: end, riff: riff, plan: plan, lowest: voice.lowest)
                    events += split.open; mutedEvents += split.muted
                } else {
                    events += notes(for: event.chord, from: event.tick, to: end, riff: riff, plan: plan)
                }
            }
            guard !events.isEmpty || !mutedEvents.isEmpty else { continue }
            if !events.isEmpty { BeatMachine.place(Pattern(length: section.length, notes: events), on: track, section: section, in: &project) }
            if let palm, !mutedEvents.isEmpty { BeatMachine.place(Pattern(length: section.length, notes: mutedEvents), on: palm, section: section, in: &project) }
            try? BackingEditor.update([section.id], in: &project) { backing in
                if !(backing.restingTracks ?? []).contains(harmonyID) { backing.restingTracks = (backing.restingTracks ?? []) + [harmonyID] }
            }
            written.append(section.id)
        }
        // A track that got no clip at all is taken out again (the last one first, so the indices stay right).
        for index in [palm, track].compactMap({ $0 }).sorted(by: >) where project.tracks.indices.contains(index) && project.tracks[index].clips.isEmpty {
            project.tracks.remove(at: index)
        }
        project.removeUnusedPatterns()
        return written
    }
}
