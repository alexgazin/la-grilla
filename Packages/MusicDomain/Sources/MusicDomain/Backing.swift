import Foundation

// MARK: - 56 · Backing templates

/// How the chord track plays its chords in a section. The chords stay the same; the
/// texture decides the rhythm and which chord tones sound, so changing a chord later
/// keeps the texture.
public enum ChordTexture: String, Codable, CaseIterable, Identifiable, Sendable {
    case sustain, pad, pulse, offbeat, strum, arpeggio, broken, handpan
    public var id: String { rawValue }
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .sustain: "Held chords"
        case .pad: "Soft pad"
        case .pulse: "Pulse"
        case .offbeat: "Offbeat stabs"
        case .strum: "Strum"
        case .arpeggio: "Arpeggio"
        case .broken: "Broken chord"
        case .handpan: "Handpan ripple"
        }
    }
    /// One line on what it plays (English; the app localizes it).
    public var summary: String {
        switch self {
        case .sustain: "The whole chord, held for its length"
        case .pad: "A wide, quiet chord with the root on top, held"
        case .pulse: "The chord repeated on every eighth"
        case .offbeat: "Short chords between the beats, reggae and house style"
        case .strum: "Guitar-like down and up strums"
        case .arpeggio: "Chord tones one by one, going up"
        case .broken: "Low note, top, middle, top: piano accompaniment"
        case .handpan: "Single tones in a 3-3-2 ripple across two octaves"
        }
    }
}

/// How the bass follows the chords in a section. The bass always takes its notes from
/// the chord that sounds, so it follows every chord change.
public enum BassStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case held, eighths, rootFifth, octaves, walking, syncopated, ostinato
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .held: "Root, held"
        case .eighths: "Root eighths"
        case .rootFifth: "Root and fifth"
        case .octaves: "Octave bounce"
        case .walking: "Walking"
        case .syncopated: "Syncopated"
        case .ostinato: "Low ostinato"
        }
    }
    public var summary: String {
        switch self {
        case .held: "One long root note for each chord"
        case .eighths: "The root on every eighth, driving"
        case .rootFifth: "Root on beat 1, fifth on beat 3"
        case .octaves: "Root and its octave in turn, disco style"
        case .walking: "Root, third, fifth and a step into the next chord"
        case .syncopated: "Funk and R&B accents off the beat"
        case .ostinato: "Root, fifth, octave in a 3-3-2 figure, handpan style"
        }
    }
}

/// A calmer or denser version of the same part: every backing track of the section
/// thins out or fills in, and the notes you wrote stay as they are.
public enum SectionEnergy: String, Codable, CaseIterable, Identifiable, Sendable {
    case calm, normal, dense
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .calm: "Calmer"
        case .normal: "As written"
        case .dense: "Denser"
        }
    }
}

/// The backing choices of one section. Nil fields keep the classic behaviour
/// (held chords, one root note per chord, the beat as programmed).
public struct SectionBacking: Codable, Equatable, Hashable, Sendable {
    public var texture: ChordTexture?
    public var bass: BassStyle?
    public var energy: SectionEnergy?
    /// The rhythm template last placed here (a `BeatPreset` id). Shown in the tables; playback
    /// uses the drum clips themselves.
    public var rhythm: String?
    /// 58: this part's own feel; nil = the song's (`Project.resolvedFeel(for:)`).
    public var feel: FeelLevel?
    /// 58: the strumming hand of the strum texture; nil = normal.
    public var strumHand: StrumHand?
    /// 60: the session players of this part (`SessionPlayers`); nil = classic backing.
    public var players: SessionPlayers?
    /// 65: how the chord track spreads its chords in this part (`ChordVoicing`, set by a generated
    /// song's `TextureSpec`); nil = the classic chord (or the 58 feel's voice leading). No schema
    /// change, like 58's feel: an older app ignores the key.
    public var voicing: ChordVoicing?
    /// 65: tracks (by id) that rest in this part: a build's bass waits for its entry, an ostinato
    /// intro is the chords alone (`StyleForms`). Their clips stay; the compiled notes leave them out.
    public var restingTracks: [UUID]?
    public init(texture: ChordTexture? = nil, bass: BassStyle? = nil, energy: SectionEnergy? = nil, rhythm: String? = nil, feel: FeelLevel? = nil, strumHand: StrumHand? = nil,
                players: SessionPlayers? = nil, voicing: ChordVoicing? = nil, restingTracks: [UUID]? = nil) {
        self.texture = texture; self.bass = bass; self.energy = energy; self.rhythm = rhythm; self.feel = feel; self.strumHand = strumHand; self.players = players
        self.voicing = voicing; self.restingTracks = restingTracks
    }
    public var resolvedTexture: ChordTexture { texture ?? .sustain }
    public var resolvedEnergy: SectionEnergy { energy ?? .normal }
    public var resolvedStrumHand: StrumHand { strumHand ?? .normal }
    /// True when the section plays exactly as it did before build 56 (texture, bass and energy;
    /// 58's feel and strum hand are not part of it yet).
    public var isClassic: Bool { resolvedTexture == .sustain && bass == nil && resolvedEnergy == .normal }
    /// Nil when nothing is chosen, so classic sections store nothing.
    public var stored: SectionBacking? {
        let chosen56 = texture != nil || bass != nil || energy != nil || rhythm != nil
        let chosen58 = feel != nil || strumHand != nil
        return chosen56 || chosen58 || players != nil || voicing != nil || restingTracks != nil ? self : nil
    }
}

// MARK: - 58 · Feel in the notes

public extension StrumHand {
    /// How long a down stroke takes across six strings.
    var milliseconds: Int {
        switch self {
        case .tight: 20
        case .normal: 32
        case .lazy: 45
        }
    }
}

/// 58 · What a feel changes in the notes of a part (strum and guitar shapes, voice leading and
/// pedal, bass articulation). `BackingRender` takes it only when the song or a part sets a feel or
/// a strum hand; nil keeps the classic render, so older songs compile the same notes.
public struct BackingFeel: Sendable {
    /// The song's feel (`Project.feel`); a part's own feel comes from its section.
    public var song: FeelLevel?
    public var bpm: Double
    /// Seeds per-note choices (strum and bass velocity) from the track's identity.
    public var dice: FeelDice
    /// This chord's voice-led notes (`VoiceLeading`), or nil to keep the written notes.
    public var voicing: [Int]?
    /// The song has a bass track (otherwise held and broken chords add a bass note).
    public var hasBass: Bool
    /// The bass plays an 808: no ghost notes on a sub.
    public var bass808: Bool

    public init(song: FeelLevel?, bpm: Double, dice: FeelDice, voicing: [Int]? = nil, hasBass: Bool = true, bass808: Bool = false) {
        self.song = song; self.bpm = bpm; self.dice = dice; self.voicing = voicing; self.hasBass = hasBass; self.bass808 = bass808
    }

    /// A part's feel: its own, else the song's, else on the grid.
    public func level(_ backing: SectionBacking) -> FeelLevel { backing.feel ?? song ?? FeelLevel.none }

    /// True when a track sounds like an 808 (a glide, or an 808 recording).
    public static func is808(_ track: Track) -> Bool {
        track.glide != nil || track.instrumentSample?.name.contains("808") == true || InstrumentCatalog.entry(track.studioSound)?.tags.contains("808") == true
    }
}

// MARK: - Rendering

/// Turns chords into the notes a texture or bass style plays. Used by `Compiler`, so
/// playback, export and every preview hear the same thing.
public enum BackingRender {
    static let step = barTicks / 16

    /// One hit of a one-bar figure, in sixteenth steps.
    struct Hit {
        enum Pick { case chord, strumDown, strumUp, upper, tone(Int) }
        var step: Int
        var length: Int
        var pick: Pick
        var accent: Int = 0
    }

    static func section(at tick: Int, in sections: [Section]) -> Section? {
        sections.first { $0.start <= tick && tick < $0.start + $0.length }
    }
    /// The choices that change the sound at a tick (the rhythm label does not, so a held chord
    /// is not struck again where only the label differs).
    /// 58: a part's own feel and strum hand split runs too (both are nil in a classic song); the
    /// bass ignores the strum hand.
    /// 65: so does a part's voicing (the bass ignores it).
    static func backing(at tick: Int, in sections: [Section], bass: Bool = false) -> SectionBacking {
        guard let backing = section(at: tick, in: sections)?.backing else { return SectionBacking() }
        return SectionBacking(texture: backing.texture, bass: backing.bass, energy: backing.energy, feel: backing.feel, strumHand: bass ? nil : backing.strumHand,
                              voicing: bass ? nil : backing.voicing)
    }

    /// Splits [start, end) at bar lines and groups bars whose `key` is equal.
    static func runs<Key: Equatable>(_ start: Int, _ end: Int, key: (Int) -> Key) -> [(start: Int, end: Int, key: Key)] {
        var result: [(start: Int, end: Int, key: Key)] = []
        var cursor = start
        while cursor < end {
            let barEnd = min(end, (cursor / barTicks + 1) * barTicks)
            let value = key(cursor)
            if let last = result.last, last.end == cursor, last.key == value { result[result.count - 1].end = barEnd }
            else { result.append((cursor, barEnd, value)) }
            cursor = barEnd
        }
        return result
    }

    // MARK: Chords

    static func figure(_ texture: ChordTexture, _ energy: SectionEnergy) -> [Hit] {
        switch (texture, energy) {
        case (.sustain, .dense), (.pad, .dense): return [Hit(step: 0, length: 8, pick: .chord, accent: 4), Hit(step: 8, length: 8, pick: .chord, accent: -6)]
        case (.sustain, _), (.pad, _): return []   // held for the whole run
        case (.pulse, .calm): return [0, 4, 8, 12].map { Hit(step: $0, length: 3, pick: .chord, accent: $0 == 0 ? 6 : 0) }
        case (.pulse, .normal): return stride(from: 0, to: 16, by: 2).map { Hit(step: $0, length: 2, pick: .chord, accent: $0 % 4 == 0 ? 6 : -4) }
        case (.pulse, .dense): return (0..<16).map { Hit(step: $0, length: 1, pick: .chord, accent: $0 % 4 == 0 ? 8 : -10) }
        case (.offbeat, .calm): return [4, 12].map { Hit(step: $0, length: 2, pick: .upper) }
        case (.offbeat, .normal): return [2, 6, 10, 14].map { Hit(step: $0, length: 1, pick: .upper) }
        case (.offbeat, .dense): return [2, 3, 6, 7, 10, 11, 14, 15].map { Hit(step: $0, length: 1, pick: .upper, accent: $0 % 2 == 0 ? 0 : -14) }
        case (.strum, .calm): return [Hit(step: 0, length: 8, pick: .strumDown, accent: 4), Hit(step: 8, length: 8, pick: .strumDown)]
        case (.strum, .normal):
            return [Hit(step: 0, length: 4, pick: .strumDown, accent: 6), Hit(step: 4, length: 2, pick: .strumDown), Hit(step: 6, length: 4, pick: .strumUp),
                    Hit(step: 10, length: 2, pick: .strumUp), Hit(step: 12, length: 2, pick: .strumDown), Hit(step: 14, length: 2, pick: .strumUp)]
        case (.strum, .dense): return stride(from: 0, to: 16, by: 2).map { Hit(step: $0, length: 2, pick: $0 % 4 == 0 ? .strumDown : .strumUp, accent: $0 == 0 ? 6 : 0) }
        case (.arpeggio, .calm): return [0, 4, 8, 12].enumerated().map { Hit(step: $0.element, length: 4, pick: .tone($0.offset)) }
        case (.arpeggio, .normal): return stride(from: 0, to: 16, by: 2).enumerated().map { Hit(step: $0.element, length: 2, pick: .tone($0.offset), accent: $0.element == 0 ? 6 : 0) }
        case (.arpeggio, .dense): return (0..<16).map { Hit(step: $0, length: 1, pick: .tone($0), accent: $0 % 4 == 0 ? 6 : -4) }
        case (.broken, .calm): return [Hit(step: 0, length: 8, pick: .tone(0), accent: 4), Hit(step: 4, length: 4, pick: .upper), Hit(step: 8, length: 8, pick: .tone(0)), Hit(step: 12, length: 4, pick: .upper)]
        case (.broken, .normal): return stride(from: 0, to: 16, by: 2).map { Hit(step: $0, length: 2, pick: .tone([0, -1, 1, -1][($0 / 2) % 4]), accent: $0 == 0 ? 6 : 0) }
        case (.broken, .dense): return (0..<16).map { Hit(step: $0, length: 1, pick: .tone([0, -1, 1, -1][$0 % 4]), accent: $0 % 4 == 0 ? 6 : -4) }
        case (.handpan, .calm): return [Hit(step: 0, length: 6, pick: .tone(0), accent: 6), Hit(step: 6, length: 6, pick: .tone(2)), Hit(step: 11, length: 5, pick: .tone(1))]
        case (.handpan, .normal): return zip([0, 3, 6, 8, 11, 14], [0, 3, 2, 1, 4, 2]).map { Hit(step: $0, length: 3, pick: .tone($1), accent: $0 == 0 || $0 == 8 ? 6 : -2) }
        case (.handpan, .dense): return zip([0, 2, 3, 6, 8, 10, 11, 14], [0, 2, 3, 4, 1, 2, 5, 3]).map { Hit(step: $0, length: 2, pick: .tone($1), accent: $0 % 8 == 0 ? 6 : -4) }
        }
    }

    /// The tones an arpeggio, broken chord or ripple walks through, low to high.
    static func field(_ notes: [Int], texture: ChordTexture) -> [Int] {
        let sorted = Array(Set(notes)).sorted()
        guard let low = sorted.first else { return [] }
        switch texture {
        case .arpeggio: return sorted + [low + 12]
        case .handpan:
            var tones = sorted
            for tone in sorted.dropFirst() where tones.count < 6 { tones.append(tone + 12) }
            return tones.map { $0 > 96 ? $0 - 12 : $0 }
        default: return sorted
        }
    }

    /// The handpan's notes that belong to the chord (ding and tone field), low to high.
    static func instrumentTones(_ pitches: [Int], instrument: [Int]?) -> [Int]? {
        guard let instrument else { return nil }
        let classes = Set(pitches.map { (($0 % 12) + 12) % 12 })
        let tones = instrument.filter { classes.contains((($0 % 12) + 12) % 12) }.sorted()
        return tones.count >= 2 ? Array(tones.prefix(6)) : nil
    }

    static func velocity(_ base: Int, accent: Int, energy: SectionEnergy, texture: ChordTexture) -> Int {
        let shift = (energy == .calm ? -10 : energy == .dense ? 4 : 0) + (texture == .pad ? -12 : 0)
        return min(127, max(1, base + accent + shift))
    }

    /// Notes for one chord sounding over [start, end) (absolute ticks). `feel` is nil for a classic
    /// song; with it, parts that play with a feel or a strum hand get guitar shapes and a timed
    /// strum (Р2), voice leading and pedal (Р3).
    ///
    /// 65: `styled` holds this chord in each voicing the song's parts ask for (`SectionBacking.voicing`,
    /// voice-led by `Compiler`); a part with a voicing plays it, thinned in calm parts and filled out in
    /// dense ones (`VoiceLeading.density`), with the root under it when the song has no bass track,
    /// all inside `reach` (the chord instrument's range). Strums keep their guitar shapes and the
    /// handpan ripple (or a handpan song) its own notes.
    public static func chordNotes(_ chord: Chord, start: Int, end: Int, velocity base: Int, sections: [Section], track: Int, instrument: [Int]? = nil, feel: BackingFeel? = nil,
                                  styled: [ChordVoicing: [Int]] = [:], hasBass: Bool = true, reach: ClosedRange<Int> = 0...127) -> [CompiledNote] {
        let written = chord.notes
        guard end > start, !written.isEmpty else { return [] }
        var result: [CompiledNote] = []
        for run in runs(start, end, key: { backing(at: $0, in: sections) }) {
            let texture = run.key.resolvedTexture, energy = run.key.resolvedEnergy
            let style = feel.map { PartFeel($0, backing: run.key, texture: texture, chord: chord) }
            var pitches = style?.keyboard(written) ?? written
            var voiced = false
            if let voicing = run.key.voicing, let notes = styled[voicing], !notes.isEmpty, instrument == nil, PartFeel.voiced.contains(texture) {
                pitches = VoiceLeading.density(notes, energy: energy, ceiling: reach.upperBound)
                let root = ((chord.root % 12) + 12) % 12
                if !hasBass, let low = pitches.min(), low % 12 != root {
                    var bass = 36 + root
                    while bass + 12 < low { bass += 12 }
                    while bass >= low { bass -= 12 }
                    if bass >= max(24, reach.lowerBound) { pitches.insert(bass, at: 0) }
                }
                voiced = true
            }
            if texture == .sustain || texture == .pad, energy != .dense {
                var held = pitches
                if texture == .pad, !voiced, let low = pitches.min() { held = pitches.filter { $0 != low } + [low + 12]; if energy == .calm { held = Array(held.suffix(3)) } }
                let v = velocity(base, accent: 0, energy: energy, texture: texture)
                result += held.map { CompiledNote(tick: run.start, duration: run.end - run.start, pitch: min(127, $0), velocity: v, track: track) }
                continue
            }
            let hits = figure(texture, energy)
            // 57: on a handpan song the ripple plays the instrument's own notes of the chord.
            let tones = texture == .handpan ? (instrumentTones(pitches, instrument: instrument) ?? field(pitches, texture: texture)) : field(pitches, texture: texture)
            let strum = style?.strum
            var notes: [CompiledNote] = []
            var played = false
            var bar = run.start / barTicks * barTicks
            while bar < run.end {
                for hit in hits {
                    let onset = bar + hit.step * step
                    guard onset >= run.start, onset < run.end else { continue }
                    played = played || onset == run.start
                    let length = min(hit.length * step - (texture == .pulse || texture == .offbeat ? step / 5 : 0), run.end - onset)
                    notes += render(hit, at: onset, length: max(30, length), pitches: pitches, tones: tones, base: base, energy: energy, texture: texture, track: track, strum: strum)
                }
                bar += barTicks
            }
            // A chord that starts between the figure's hits is still heard when it starts.
            if !played, texture != .offbeat {
                let next = hits.map { run.start / barTicks * barTicks + $0.step * step }.filter { $0 > run.start }.min() ?? run.end
                let length = min(run.end, max(next, run.start + 2 * step)) - run.start
                notes += render(Hit(step: 0, length: 0, pick: texture == .strum ? .strumDown : .chord), at: run.start, length: length,
                                pitches: pitches, tones: tones, base: base, energy: energy, texture: texture, track: track, strum: strum)
            }
            // 58 · Р3: broken chords, arpeggios and the ripple ring on until the chord changes.
            if style?.pedal == true { notes = VoiceLeading.pedal(notes, until: run.end) }
            result += notes
        }
        return result
    }

    static func render(_ hit: Hit, at onset: Int, length: Int, pitches: [Int], tones: [Int], base: Int, energy: SectionEnergy, texture: ChordTexture, track: Int, strum: Strum? = nil) -> [CompiledNote] {
        let v = velocity(base, accent: hit.accent, energy: energy, texture: texture)
        func note(_ pitch: Int, _ tick: Int, _ duration: Int, _ velocity: Int) -> CompiledNote {
            CompiledNote(tick: tick, duration: max(1, duration), pitch: min(127, max(0, pitch)), velocity: min(127, max(1, velocity)), track: track)
        }
        let sorted = pitches.sorted()
        switch hit.pick {
        case .chord: return sorted.map { note($0, onset, length, v) }
        case .upper: return (sorted.count > 2 ? Array(sorted.dropFirst()) : sorted).map { note($0, onset, length, v) }
        case .strumDown:
            if let strum { return strum.down(at: onset, length: length, velocity: v).map { note($0.pitch, $0.tick, $0.duration, $0.velocity) } }
            return sorted.enumerated().compactMap { index, pitch in
                let delay = min(index * 18, length - 1)
                return note(pitch, onset + delay, length - delay, v - index * 2)
            }
        case .strumUp:
            if let strum { return strum.up(at: onset, length: length, velocity: v).map { note($0.pitch, $0.tick, $0.duration, $0.velocity) } }
            return Array(sorted.suffix(3).reversed()).enumerated().map { index, pitch in
                let delay = min(index * 15, length - 1)
                return note(pitch, onset + delay, length - delay, v - 12)
            }
        case .tone(let index):
            guard !tones.isEmpty else { return [] }
            let position = index < 0 ? tones.count - 1 : index % tones.count
            return [note(tones[position], onset, length, v)]
        }
    }

    // MARK: Feel (58 · Р2, Р3)

    /// One string of a strum: when it sounds, how long and how hard.
    struct StrumNote { var tick: Int; var duration: Int; var pitch: Int; var velocity: Int }

    /// A strum timed in milliseconds across guitar strings (Р2): down strokes cross every string
    /// low to high, up strokes only the top three or four, high to low and 0.7× as spread. With a
    /// feel the velocity follows the hand (±15 % per string, seeded); on the grid it stays flat.
    struct Strum {
        /// Pitches of the sounding strings, low to high (one per string).
        var strings: [Int]
        /// Ticks a down stroke takes across six strings.
        var spread: Double
        var humanize: Bool
        var dice: FeelDice

        static let downProfile = [0.92, 0.96, 1.0, 1.0, 0.97, 0.94]
        static let upProfile = [1.0, 0.95, 0.9, 0.85]

        /// Ticks for six strings at a tempo, kept under half a sixteenth so a strum stays one
        /// group for `PlaybackFeel`.
        static func spread(milliseconds: Int, bpm: Double) -> Double {
            min(Double(milliseconds) * PlaybackFeel.ticks(perMillisecond: bpm), Double(BackingRender.step / 2 - 10))
        }

        func shaped(_ velocity: Int, factor: Double, tick: Int, pitch: Int) -> Int {
            guard humanize else { return velocity }
            let wobble = 1 + 0.15 * dice.signed(tick: tick, pitch: pitch, salt: 5)
            return Int((Double(velocity) * factor * wobble).rounded())
        }

        func down(at onset: Int, length: Int, velocity: Int) -> [StrumNote] {
            let gap = spread / 5
            let first = max(0, 6 - strings.count)
            return strings.enumerated().map { index, pitch in
                let delay = min(Int((gap * Double(index)).rounded()), length - 1)
                let factor = Self.downProfile[min(5, first + index)]
                return StrumNote(tick: onset + delay, duration: length - delay, pitch: pitch, velocity: shaped(velocity, factor: factor, tick: onset, pitch: pitch))
            }
        }

        func up(at onset: Int, length: Int, velocity: Int) -> [StrumNote] {
            let four = strings.count >= 4 && dice.unit(tick: onset, pitch: strings.last ?? 0, salt: 6) >= 0.5
            let count = four ? 4 : min(3, strings.count)
            let gap = spread * 0.7 / 5
            let base = humanize ? Int((Double(velocity) * 0.86).rounded()) : velocity - 12
            return Array(strings.suffix(count).reversed()).enumerated().map { index, pitch in
                let delay = min(Int((gap * Double(index)).rounded()), length - 1)
                return StrumNote(tick: onset + delay, duration: length - delay, pitch: pitch, velocity: shaped(base, factor: Self.upProfile[min(3, index)], tick: onset, pitch: pitch))
            }
        }
    }

    /// What a part's feel decides for one chord in one run.
    struct PartFeel {
        let feel: BackingFeel
        let level: FeelLevel
        let texture: ChordTexture
        let chord: Chord
        let hand: StrumHand?

        init(_ feel: BackingFeel, backing: SectionBacking, texture: ChordTexture, chord: Chord) {
            self.feel = feel; self.texture = texture; self.chord = chord; hand = backing.strumHand
            level = feel.level(backing)
        }

        static let voiced: Set<ChordTexture> = [.sustain, .pad, .pulse, .offbeat, .broken, .arpeggio]
        static let pedalled: Set<ChordTexture> = [.broken, .arpeggio, .handpan]

        var lively: Bool { level != FeelLevel.none }
        var pedal: Bool { lively && Self.pedalled.contains(texture) }

        /// Keyboard notes: the voice-led chord (Р3) and, without a bass track, a bass note in the
        /// left hand under held and broken chords.
        func keyboard(_ written: [Int]) -> [Int] {
            guard lively, Self.voiced.contains(texture), let voicing = feel.voicing, !voicing.isEmpty else { return written }
            guard !feel.hasBass, texture == .sustain || texture == .broken, let low = voicing.min() else { return voicing }
            let bass = 40 + (chord.root - 4 + 12) % 12
            return bass < low ? [bass] + voicing : voicing
        }

        /// The timed strum, when this part plays one (a feel or a strum hand is set).
        var strum: Strum? {
            guard texture == .strum, lively || hand != nil else { return nil }
            let strings = chord.voicedNotes == nil ? (GuitarShapes.pitches(for: chord) ?? chord.notes) : chord.notes
            let spread = Strum.spread(milliseconds: (hand ?? .normal).milliseconds, bpm: feel.bpm)
            return Strum(strings: strings.sorted(), spread: spread, humanize: lively, dice: feel.dice)
        }
    }

    // MARK: Bass

    struct BassHit { var step: Int; var length: Int; var tone: BassTone; var accent: Int = 0 }
    enum BassTone { case root, third, fifth, octave, approach }

    static func bassFigure(_ style: BassStyle, _ energy: SectionEnergy) -> [BassHit] {
        switch (style, energy) {
        case (.held, .dense): return [BassHit(step: 0, length: 8, tone: .root), BassHit(step: 8, length: 8, tone: .root, accent: -6)]
        case (.held, _): return []
        case (.eighths, .calm): return [0, 4, 8, 12].map { BassHit(step: $0, length: 4, tone: .root) }
        case (.eighths, .normal): return stride(from: 0, to: 16, by: 2).map { BassHit(step: $0, length: 2, tone: .root, accent: $0 % 4 == 0 ? 4 : -4) }
        case (.eighths, .dense): return stride(from: 0, to: 16, by: 2).map { BassHit(step: $0, length: 2, tone: $0 == 14 ? .octave : .root, accent: $0 % 4 == 0 ? 6 : -2) }
        case (.rootFifth, .calm): return [BassHit(step: 0, length: 16, tone: .root)]
        case (.rootFifth, .normal): return [BassHit(step: 0, length: 8, tone: .root, accent: 4), BassHit(step: 8, length: 8, tone: .fifth)]
        case (.rootFifth, .dense): return zip([0, 4, 8, 12], [BassTone.root, .fifth, .octave, .fifth]).map { BassHit(step: $0, length: 4, tone: $1) }
        case (.octaves, .calm): return zip([0, 4, 8, 12], [BassTone.root, .octave, .root, .octave]).map { BassHit(step: $0, length: 3, tone: $1) }
        case (.octaves, .normal): return stride(from: 0, to: 16, by: 2).map { BassHit(step: $0, length: 1, tone: $0 % 4 == 0 ? .root : .octave, accent: $0 % 4 == 0 ? 4 : -2) }
        case (.octaves, .dense): return stride(from: 0, to: 16, by: 2).map { BassHit(step: $0, length: 1, tone: $0 % 4 == 0 ? .root : .octave) } + [BassHit(step: 15, length: 1, tone: .octave, accent: -10)]
        case (.walking, .calm): return [BassHit(step: 0, length: 8, tone: .root), BassHit(step: 8, length: 8, tone: .fifth)]
        case (.walking, .normal): return zip([0, 4, 8, 12], [BassTone.root, .third, .fifth, .approach]).map { BassHit(step: $0, length: 4, tone: $1, accent: $0 == 0 ? 4 : 0) }
        case (.walking, .dense): return zip([0, 4, 8, 12, 14], [BassTone.root, .third, .fifth, .octave, .approach]).map { BassHit(step: $0, length: $0 >= 12 ? 2 : 4, tone: $1) }
        case (.syncopated, .calm): return [BassHit(step: 0, length: 6, tone: .root, accent: 4), BassHit(step: 6, length: 4, tone: .root), BassHit(step: 10, length: 4, tone: .fifth)]
        case (.syncopated, .normal):
            return [BassHit(step: 0, length: 3, tone: .root, accent: 6), BassHit(step: 3, length: 2, tone: .root, accent: -6), BassHit(step: 6, length: 2, tone: .fifth),
                    BassHit(step: 10, length: 2, tone: .octave), BassHit(step: 12, length: 3, tone: .root)]
        case (.syncopated, .dense):
            return bassFigure(.syncopated, .normal) + [BassHit(step: 14, length: 1, tone: .fifth, accent: -8), BassHit(step: 15, length: 1, tone: .octave, accent: -8)]
        case (.ostinato, .calm): return zip([0, 6, 8], [BassTone.root, .fifth, .root]).map { BassHit(step: $0, length: $0 == 6 ? 2 : 6, tone: $1) }
        case (.ostinato, .normal): return zip([0, 3, 6, 8, 11, 14], [BassTone.root, .fifth, .octave, .root, .fifth, .octave]).map { BassHit(step: $0, length: 3, tone: $1, accent: $0 % 8 == 0 ? 4 : -2) }
        case (.ostinato, .dense): return zip([0, 2, 3, 6, 8, 10, 11, 14], [BassTone.root, .fifth, .octave, .fifth, .root, .fifth, .octave, .fifth]).map { BassHit(step: $0, length: 2, tone: $1) }
        }
    }

    /// 58 · Р4: bass styles that take a ghost note before a chord change.
    static let ghostStyles: Set<BassStyle> = [.eighths, .syncopated, .rootFifth, .octaves]
    /// The muted ghost note: a sixteenth before the change, a thirty-second long.
    public static let ghostVelocity = 36
    /// The gate of a played bass line under a feel (held roots keep the song's gate).
    public static let feelGate = 0.85

    /// Bass notes for one chord over [start, end). `next` is the chord that follows (for
    /// walking lines). Sections without a bass style or energy play one held root, as before.
    /// With `feel` (58 · Р4) a part that plays with a feel gets fingers instead of a gate: a 0.85
    /// gate on played lines, ±4 velocity per note and, in Natural and Loose, a muted ghost note a
    /// sixteenth before the chord changes (not on an 808).
    public static func bassNotes(_ chord: Chord, next: Chord?, start: Int, end: Int, project: Project, track: Int, feel: BackingFeel? = nil) -> [CompiledNote] {
        guard end > start else { return [] }
        // 65: inside the bass instrument's range (`Compiler.bassFloor`; a classic bass as before).
        let floor = Compiler.bassFloor(project.tracks[track])
        let root = Compiler.bassPitch(for: chord, register: project.bassOctave, floor: floor)
        let classes = Set(chord.notes.map { (($0 % 12) + 12) % 12 })
        let rootClass = ((root % 12) + 12) % 12
        // 74: the bass takes the chord's own fifth (a diminished chord's b5, an augmented chord's #5), measured from the
        // chord's root, so a slash bass such as G/B walks the G (a minor third above the B), not an F♯ the chord does not hold.
        // A suspended chord's walking "third" is its own 4th or 2nd, not a major third that the chord leaves out.
        func has(_ interval: Int) -> Bool { classes.contains((rootClass + interval) % 12) }
        let chordRootClass = ((chord.root % 12) + 12) % 12
        func hasAboveChordRoot(_ interval: Int) -> Bool { classes.contains((chordRootClass + interval) % 12) }
        let fifthAbove = hasAboveChordRoot(7) ? 7 : hasAboveChordRoot(6) ? 6 : hasAboveChordRoot(8) ? 8 : 7
        let fifth = ((chordRootClass + fifthAbove) - rootClass + 12) % 12
        let hasThird = has(3) || has(4)
        let third = has(3) && !has(4) ? 3 : (!hasThird && has(5) ? 5 : (!hasThird && has(2) ? 2 : 4))
        let nextRoot = next.map { Compiler.bassPitch(for: $0, register: project.bassOctave, floor: floor) }
        func pitch(_ tone: BassTone, lastBar: Bool) -> Int {
            switch tone {
            case .root: return root
            case .third: return root + third
            case .fifth: return root + fifth
            case .octave: return root + 12 <= 72 ? root + 12 : root
            case .approach:
                guard lastBar, let target = nextRoot, target != root else { return root + fifth + 2 <= 72 ? root + fifth + 2 : root + third }
                let below = target - 1
                return abs(below - root) <= 7 ? below : (target > root ? root + fifth + 1 : root - 1)
            }
        }
        var result: [CompiledNote] = []
        for run in runs(start, end, key: { backing(at: $0, in: project.sections, bass: true) }) {
            let style = run.key.bass, energy = run.key.resolvedEnergy
            let shift = energy == .calm ? -10 : energy == .dense ? 4 : 0
            let hits = bassFigure(style ?? .held, energy)
            let level = feel.map { $0.level(run.key) } ?? FeelLevel.none
            let fingers = feel.flatMap { level == FeelLevel.none ? nil : $0.dice }
            let gate = fingers == nil ? project.bassGate : min(project.bassGate, feelGate)
            /// ±4 velocity per note under a feel (seeded by the track, tick and pitch).
            func velocity(_ value: Int, tick: Int, pitch: Int) -> Int {
                let wobble = fingers.map { Int(($0.signed(tick: tick, pitch: pitch, salt: 11) * 4).rounded()) } ?? 0
                return min(127, max(1, value + wobble))
            }
            if hits.isEmpty {
                result.append(CompiledNote(tick: run.start, duration: max(1, Int(Double(run.end - run.start) * project.bassGate)), pitch: root,
                                           velocity: velocity(94 + shift, tick: run.start, pitch: root), track: track, instrument: 2))
                continue
            }
            let first = result.count
            var played = false
            var bar = run.start / barTicks * barTicks
            while bar < run.end {
                let lastBar = bar + barTicks >= end
                for hit in hits {
                    let onset = bar + hit.step * step
                    guard onset >= run.start, onset < run.end else { continue }
                    played = played || onset == run.start
                    let length = max(30, Int(Double(min(hit.length * step, run.end - onset)) * gate))
                    let note = min(127, max(0, pitch(hit.tone, lastBar: lastBar)))
                    result.append(CompiledNote(tick: onset, duration: min(length, run.end - onset), pitch: note,
                                               velocity: velocity(94 + hit.accent + shift, tick: onset, pitch: note), track: track, instrument: 2))
                }
                bar += barTicks
            }
            if !played {
                let next = hits.map { run.start / barTicks * barTicks + $0.step * step }.filter { $0 > run.start }.min() ?? run.end
                let length = max(30, Int(Double(min(run.end, max(next, run.start + 2 * step)) - run.start) * gate))
                result.append(CompiledNote(tick: run.start, duration: min(length, run.end - run.start), pitch: root, velocity: velocity(94 + shift, tick: run.start, pitch: root), track: track, instrument: 2))
            }
            // A muted ghost note a sixteenth before the chord changes (Natural and Loose).
            let ghostTick = run.end - step
            let changes = next.map { $0 != chord } ?? false
            guard let feel, level == .natural || level == .loose, !feel.bass808, changes, run.end == end, ghostTick > run.start,
                  let chosen = style, ghostStyles.contains(chosen), !result[first...].contains(where: { $0.tick == ghostTick }) else { continue }
            for index in first..<result.count where result[index].tick < ghostTick && result[index].tick + result[index].duration > ghostTick {
                result[index].duration = ghostTick - result[index].tick
            }
            result.append(CompiledNote(tick: ghostTick, duration: step / 2, pitch: root, velocity: ghostVelocity, track: track, instrument: 2))
        }
        return result
    }

    // MARK: Drums

    static let thinnedPads: Set<Int> = [2, 10, 11, 14]
    static let fillPads: Set<Int> = [6, 7, 8, 9]

    /// Calmer sections drop ghost notes, fills and in-between hats; denser ones add
    /// sixteenth hats and a crash on the first beat. Notes you wrote stay in the pattern.
    public static func shapeDrums(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        // 68: a drummer's phrases (`DrumPhrases`) were chosen calm or full for their part and keep every
        // ghost note as played.
        let shaped = project.sections.filter { ($0.backing?.resolvedEnergy ?? .normal) != .normal && !DrumPhrases.plays($0, in: project) }
        guard !shaped.isEmpty, let drumsIndex = project.tracks.firstIndex(where: { $0.role == .drums }) else { return notes }
        var result: [CompiledNote] = []
        result.reserveCapacity(notes.count)
        for note in notes {
            guard note.pad >= 0, let section = shaped.first(where: { $0.start <= note.tick && note.tick < $0.start + $0.length }) else { result.append(note); continue }
            if section.backing?.resolvedEnergy == .calm {
                let stepInBar = (note.tick % barTicks) / step
                let offSixteenth = note.tick % step == 0 && stepInBar % 2 == 1
                if note.velocity < 45 || (thinnedPads.contains(note.pad) && offSixteenth) || (fillPads.contains(note.pad) && note.tick != section.start) { continue }
                var softer = note; softer.velocity = max(1, Int(Double(note.velocity) * 0.85)); result.append(softer)
            } else { result.append(note) }
        }
        let hatMuted = project.tracks[drumsIndex].isPadMuted(2)
        // 64: the hats and crash a dense part adds play pads the recorded kit has (`RecordedKits.padMap`).
        let kitPad = RecordedKits.padMap(for: project.tracks[drumsIndex])
        let hat = kitPad[2], crash = kitPad[9]
        for section in shaped where section.backing?.resolvedEnergy == .dense {
            let inside = result.filter { $0.track == drumsIndex && $0.pad >= 0 && $0.tick >= section.start && $0.tick < section.start + section.length }
            guard inside.contains(where: { $0.pad == 0 || $0.pad == 1 || $0.pad == 4 }) else { continue }
            let hats = Set(inside.filter { $0.pad == 2 }.map(\.tick))
            if !hatMuted {
                for tick in hats where tick % (2 * step) == 0 && !hats.contains(tick + step) && tick + step < section.start + section.length {
                    let velocity = inside.first { $0.pad == 2 && $0.tick == tick }?.velocity ?? 90
                    result.append(CompiledNote(tick: tick + step, duration: 120, pitch: Compiler.drumMap[hat], velocity: max(1, Int(Double(velocity) * 0.6)), track: drumsIndex, pad: hat, instrument: 1))
                }
            }
            if !inside.contains(where: { ($0.pad == 9 || $0.pad == crash) && $0.tick == section.start }), !project.tracks[drumsIndex].isPadMuted(9) {
                result.append(CompiledNote(tick: section.start, duration: 120, pitch: Compiler.drumMap[crash], velocity: 100, track: drumsIndex, pad: crash, instrument: 1))
            }
        }
        return result
    }
}
