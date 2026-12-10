import Foundation

/// Arrange generated harmony into playable sections with independent rhythm and bass variations.
enum GrooveArrangement {
    static func make(from project: Project, chords: [Chord], brief: TrackBrief, prompt: String = "") throws -> Project {
        guard chords.count == brief.bars, (0..<brief.bars).contains(brief.introBars) else {
            throw SketchError.invalidPlan
        }
        var song = project
        var harmony = song.tracks[0], drums = song.tracks[1]
        var bass = Track(role: .melody), lead = Track(role: .melody)
        bass.name = NSLocalizedString("Bass", comment: "Editable instrumental bass line")
        bass.presetVersion = SoundPalette.warm.rawValue
        bass.gain = -4
        lead.gain = -11
        harmony.presetVersion = SoundPalette.warm.rawValue
        harmony.gain = -9
        drums.gain = -3
        harmony.clips = []
        drums.clips = []
        song.tracks = [harmony, drums, bass, lead]
        song.sections = []
        song.patterns = []

        let split = brief.introBars > 0 ? brief.introBars : brief.bars / 2
        // 65: a description that wants no beat and names no groove («тихий эмбиент без ударных:
        // живой хэндпан и бансури») plays its genre's texture on the bar over a held root, as a
        // relaxed part of a song form does: no house stabs, no club bass line under the handpan.
        let calm = brief.beatlessGenre.map { RulesBackingComposer.defaults(for: $0).texture }
        let drumSeed = brief.seed &+ brief.drumVariation
        let bassSeed = brief.seed &+ brief.bassVariation
        // 66: the style profile (its groove reaches the drums through `GrooveSpec.trackBuilder`): the
        // keys' texture for a chords technique (a handpan picking its ostinato), the bass's and lead's
        // techniques (a bowed cello, sax long tones).
        let profile = brief.styleProfile
        let keysTexture: ChordTexture? = profile.flatMap { style in
            style.technique(for: .chords) == nil ? nil : style.texture(.sustain, calm: false, chordsInstrument: brief.instruments?.chords)
        }
        let bassTechnique = profile?.technique(for: .bass), leadTechnique = profile?.technique(for: .lead)
        let density = profile?.density ?? .medium
        var previousVoicing: [Int] = []
        // 65: the drums play a groove of the library in the description's feel (`GrooveLibrary`):
        // the first part lighter (an intro without the backbeat), the hook opened up, seeded by the
        // brief's variation and drum variation; a fill and crash lead into the hook.
        let grooves = GrooveLibrary.enabled && brief.drums != false
        let roles: [GrooveSpec.Role] = [brief.introBars > 0 ? .intro : .verse, .chorus]
        for (part, range) in [(0, 0..<split), (1, split..<brief.bars)] {
            let length = range.count * barTicks
            let sectionName = part == 0 ? (brief.introBars > 0 ? "Intro" : "Verse") : "Hook"
            var section = Section(name: NSLocalizedString(sectionName, comment: "Generated section"),
                                  start: range.lowerBound * barTicks, length: length)
            if let calm { section.backing = SectionBacking(texture: calm == .sustain ? nil : calm, energy: part == 0 ? .calm : nil).stored }
            else if let keysTexture {
                section.backing = SectionBacking(texture: keysTexture == .sustain ? nil : keysTexture, energy: density == .sparse && part == 0 ? .calm : nil).stored
            }
            song.sections.append(section)
            var keys = Pattern(length: length), beat = Pattern(length: length)
            var low = Pattern(length: length), tune = Pattern(length: length)
            let groove = grooves ? GrooveLibrary.groove(GrooveSpec.trackBuilder(brief, prompt: prompt, role: roles[part]), bars: range.count) : nil
            if let groove { beat.template = groove.template }
            for bar in range {
                let at = (bar - range.lowerBound) * barTicks
                let end = brief.endBreak && bar == brief.bars - 1 ? barTicks / 2 : barTicks
                var chord = chords[bar]
                if let voiced = try? HarmonyLab.voicing(chord, previous: previousVoicing, low: 48, high: 82) {
                    chord.voicedNotes = voiced
                }
                previousVoicing = chord.notes
                let nextChord = chords[(bar + 1) % chords.count]
                // 61: a description that wants no drums ("handpan and bansuri flute") leaves them out.
                if let groove {
                    beat.drums += groove.events.filter { $0.tick >= at && $0.tick < at + barTicks && $0.tick - at + 120 <= end }
                } else if brief.drums != false {
                    beat.drums += percussion(style: brief.style, feel: brief.hipHopFeel, seed: drumSeed, bar: bar, lift: part == 1)
                        .filter { $0.tick + 120 <= end }
                        .map { DrumEvent(tick: at + $0.tick, pad: $0.pad, velocity: $0.velocity) }
                }
                if calm != nil {
                    low.notes?.append(NoteEvent(tick: at, duration: min(end, 2*ppq), pitch: 36+(chord.slashBass ?? chord.root), velocity: 74))
                } else if let bassTechnique, let line = Self.styledBass(chord, next: nextChord, technique: bassTechnique, density: density, seed: bassSeed,
                                                                         bar: bar, lift: part == 1, end: end, at: at) {
                    low.notes?.append(contentsOf: line)
                } else {
                    low.notes?.append(contentsOf: bassLine(chord, next: nextChord, style: brief.style, feel: brief.hipHopFeel, seed: bassSeed,
                                                           bar: bar, lift: part == 1, end: end, at: at))
                }
                let phrase = leadTechnique == .longTones
                    ? Self.longTones(chord, seed: brief.seed, bar: bar, lift: part == 1, sparse: density == .sparse, end: end, at: at)
                    : melody(chord, style: brief.style, seed: brief.seed, bar: bar, lift: part == 1, end: end, at: at)
                if bar >= brief.introBars, calm != nil || keysTexture != nil {
                    keys.chords.append(ChordEvent(tick: at + brief.keysOffset, duration: end - brief.keysOffset, chord: chord))
                    tune.notes?.append(contentsOf: phrase)
                } else if bar >= brief.introBars {
                    let stab = (brief.style == .house ? ppq / 2 : 0) + brief.keysOffset
                    keys.chords.append(ChordEvent(tick: at + stab, duration: min(end-stab, part == 1 ? 2*ppq : 3*ppq), chord: chord))
                    if part == 1 && end == barTicks {
                        keys.chords.append(ChordEvent(tick: at + 5*ppq/2 + brief.keysOffset, duration: ppq, chord: chord))
                    }
                    tune.notes?.append(contentsOf: phrase)
                }
            }
            for (index, pattern) in [keys, beat, low, tune].enumerated() {
                guard !pattern.chords.isEmpty || !pattern.drums.isEmpty || !(pattern.notes ?? []).isEmpty else { continue }
                song.patterns.append(pattern)
                song.tracks[index].clips.append(Clip(patternID: pattern.id, start: section.start, length: length))
            }
        }
        // 65: the style's transitions first (`StyleForms`), then the groove's where none was chosen. From
        // the recipe alone (its style and profile), so a reopened recipe plays the same transitions.
        if StyleForms.enabled { StyleForms.addTransitions(&song, words: brief.style.title, profile: brief.styleProfile) }
        if grooves {
            GrooveLibrary.ensureTransitions(in: &song, feel: GrooveSpec.trackBuilder(brief, prompt: prompt).feel, seed: UInt64(drumSeed), roles: roles)
        }
        try song.validate()
        return song
    }

    static func percussion(style: SketchStyle, feel: HipHopFeel, seed: UInt32, bar: Int, lift: Bool) -> [DrumEvent] {
        let variation = Int(seed % 4)
        let answer = bar % 2 == 1
        var hits: [DrumEvent] = []
        func hit(_ t: Int, _ pad: Int, _ v: Int) { hits.append(DrumEvent(tick: t, pad: pad, velocity: v)) }
        let kicks: [Int]
        switch style {
        case .house: kicks = [0, 960, 1920, 2880]
        case .hipHop:
            let pockets = feel == .westCoast ? [[0,1440,1920,3120],[0,1680,2400],[0,960,2160,3360],[0,1440,2640]] : [[0,1440,2160], [0,1680,1920], [0,1200,2400], [0,720,2160]]
            kicks = pockets[(variation + (answer ? 1 : 0)) % pockets.count]
        case .jazz: kicks = answer ? [0, 2240] : [0, 1920]
        }
        for (n,t) in kicks.enumerated() { hit(t, 0, n == 0 ? 113 : 95) }
        for t in [ppq, 3*ppq] {
            hit(t + (style == .hipHop && feel == .boomBap ? 24 + variation*5 : 0), style == .house ? 4 : 1, style == .jazz ? 68 : 105)
        }
        if style == .hipHop && feel == .westCoast {
            for t in [ppq, 3*ppq] { hit(t+8, 4, 86) }
        }
        for eighth in 0..<8 {
            let off = eighth % 2 == 1
            let swing = style == .hipHop && feel == .boomBap ? 42 + variation*12 : (style == .jazz ? ppq/6 : 0)
            let pad = style == .jazz ? 10 : (lift && eighth == 7 && answer ? 3 : 2)
            hit(eighth*ppq/2 + (off ? swing : 0), pad, (off ? 55 : 77) + (bar + eighth + variation)%9)
        }
        if answer && (Int((seed >> 2) % 4) + bar) % 3 == 0 {
            hit(style == .jazz ? 2*ppq + 2*ppq/3 : 2*ppq + 3*ppq/4, 1, 39 + variation*3)
        }
        if lift && bar % 4 == 3 { hit(3*ppq + ppq/4, 1, 47); hit(3*ppq + 3*ppq/4, 1, 61) }
        return hits.sorted { ($0.tick, $0.pad) < ($1.tick, $1.pad) }
    }

    static func bassLine(_ chord: Chord, next: Chord, style: SketchStyle, feel: HipHopFeel, seed: UInt32,
                                 bar: Int, lift: Bool, end: Int, at: Int) -> [NoteEvent] {
        let root = 36 + (chord.slashBass ?? chord.root)
        let fifth = 36 + chord.root + (chord.effectiveIntervals.first(where: { (6...8).contains($0) }) ?? 7)
        let nextRoot = 36 + (next.slashBass ?? next.root)
        let v = Int(seed % 4)
        let positions: [Int]
        switch style {
        case .house: positions = [0, 480, 1440, 1920, 2400, 3360]
        case .hipHop: positions = feel == .westCoast ? [0,720,1440,1920,2640,3120] : [[0,1440,2160], [0,1680,2400], [0,1200,2160], [0,720,1920]][v]
        case .jazz: positions = [0, 960, 1920, 2880]
        }
        let ticks = positions + (lift && bar % 2 == 1 ? [3600] : [])
        return ticks.enumerated().compactMap { i,t in
            guard t < end else { return nil }
            let nextTick = i+1 < ticks.count ? ticks[i+1] : barTicks
            let pitch = t == 3600 ? nextRoot-1 : (i == 0 || i % 3 == 2 ? root : ((i + v + bar) % 2 == 0 ? fifth : root+12))
            let gate = style == .house || (style == .hipHop && feel == .westCoast) ? 0.58 : (style == .jazz ? 0.86 : 0.75)
            let duration = min(end-t, Int(Double(nextTick-t)*gate))
            return NoteEvent(tick: at+t, duration: duration, pitch: pitch, velocity: i == 0 ? 109 : 86+(i+v)%12)
        }
    }

    private static func melody(_ chord: Chord, style: SketchStyle, seed: UInt32,
                               bar: Int, lift: Bool, end: Int, at: Int) -> [NoteEvent] {
        let tones = Array(Set(chord.notes.map { 60 + ($0 % 12) })).sorted()
        let motif = [[0,1,2,1],[2,1,0,1],[1,0,2,0],[0,2,1,2]][Int(seed % 4)]
        let alternate = (seed >> 2) % 2 == 1
        let onsets: [Int]
        switch style {
        case .jazz: onsets = alternate ? [0, 960, 1600, 2880] : [0, 640, 1600, 2560]
        case .house: onsets = alternate ? [0, 720, 1440, 2400] : [0, 480, 1680, 2880]
        case .hipHop: onsets = alternate ? [0, 720, 1920, 2640] : [240, 960, 1680, 2640]
        }
        return onsets.enumerated().compactMap { i,t in
            guard t < end, lift || i < 2 else { return nil }
            let degree = bar % 4 == 3 && i == 3 ? 0 : motif[i]
            let pitch = tones[degree % tones.count] + (lift && bar % 4 == 3 ? 12 : 0)
            return NoteEvent(tick: at+t, duration: min(end-t, i == 3 ? 720 : 420), pitch: pitch, velocity: i == 0 ? 91 : 78)
        }
    }
}

extension GrooveArrangement {
    static func make(form: SongFormBrief, brief: TrackBrief, name: String, prompt: String = "") throws -> Project {
        try form.validate()
        var song = Project(name: name, bars: form.totalBars)
        song.bpm = Double(brief.tempo)
        song.keyRoot = brief.root
        song.minor = brief.minor
        song.sections.removeAll()
        song.patterns.removeAll()
        var bass = Track(role: .melody)
        bass.name = NSLocalizedString("Bass", comment: "Editable instrumental bass line")
        bass.presetVersion = SoundPalette.warm.rawValue
        song.tracks = [Track(role: .harmony), Track(role: .drums), bass, Track(role: .melody)]
        song.tracks[0].gain = -9
        song.tracks[3].gain = -11

        var patternsByPart: [[Pattern]] = []
        // 65: each part's drums are a groove of the library (`GrooveLibrary`), its role read from
        // the part's name; a relaxed part plays it calm.
        let grooves = GrooveLibrary.enabled && brief.drums != false
        for (index, part) in form.parts.enumerated() {
            let cycle = try part.chords()
            let length = part.bars * barTicks
            var keys = Pattern(length: length), drums = Pattern(length: length)
            var low = Pattern(length: length), lead = Pattern(length: length)
            var previous: [Int] = []
            var spec = GrooveSpec.trackBuilder(brief, prompt: prompt, role: GrooveSpec.Role(section: form.title(index)))
            if part.relaxed { spec.energy = min(spec.energy, 0.35); spec.density = min(spec.density, 0.35) }
            let groove = grooves ? GrooveLibrary.groove(spec, bars: part.bars) : nil
            if let groove { drums.template = groove.template }
            for bar in 0..<part.bars {
                let at = bar * barTicks
                var chord = cycle[bar * cycle.count / part.bars]
                chord.voicedNotes = try HarmonyLab.voicing(chord, previous: previous, low: 48, high: 82)
                previous = chord.notes
                keys.chords.append(ChordEvent(tick: at + brief.keysOffset, duration: min(barTicks - brief.keysOffset, part.relaxed ? barTicks : 2*ppq), chord: chord))
                let drumSeed = brief.seed &+ brief.drumVariation
                // 61: no drums when the description wants none.
                let hits = brief.drums == false ? [] : groove.map { groove in
                    groove.events.filter { $0.tick >= at && $0.tick < at + barTicks }.map { DrumEvent(tick: $0.tick - at, pad: $0.pad, velocity: $0.velocity) }
                } ?? percussion(style: brief.style, feel: brief.hipHopFeel, seed: drumSeed, bar: bar, lift: !part.relaxed)
                for hit in hits {
                    if form.offbeatHats && [2,3,10].contains(hit.pad) { continue }
                    // A musician's form on four on the floor («прямая бочка») keeps a straight kick: the
                    // groove's phrase turns keep their ghost notes, never a pushed kick.
                    if groove != nil && spec.feel == .fourOnTheFloor && hit.pad == 0 && hit.tick % ppq != 0 { continue }
                    if part.relaxed && hit.velocity < 64 && groove == nil { continue }
                    var event = DrumEvent(tick: at+hit.tick, pad: hit.pad, velocity: part.relaxed && groove == nil ? hit.velocity*2/3 : hit.velocity)
                    event.ratchet = groove == nil ? nil : groove?.events.first { $0.tick == at + hit.tick && $0.pad == hit.pad }?.ratchet
                    drums.drums.append(event)
                }
                if form.offbeatHats && brief.drums != false {
                    for beat in 0..<4 {
                        drums.drums.append(DrumEvent(tick: at+beat*ppq+ppq/2, pad: 2, velocity: part.relaxed ? 57 : 82))
                    }
                }
                let next = cycle[((bar+1) % part.bars) * cycle.count / part.bars]
                if part.relaxed {
                    low.notes?.append(NoteEvent(tick: at, duration: 2*ppq, pitch: 36+(chord.slashBass ?? chord.root), velocity: 74))
                } else {
                    low.notes?.append(contentsOf: bassLine(chord, next: next, style: brief.style, feel: brief.hipHopFeel,
                                                         seed: brief.seed &+ brief.bassVariation, bar: bar, lift: true, end: barTicks, at: at))
                }
                let phrase = melody(chord, style: brief.style, seed: brief.seed, bar: bar, lift: !part.relaxed, end: barTicks, at: at)
                lead.notes?.append(contentsOf: part.relaxed ? phrase.prefix(1).map {
                    NoteEvent(tick: $0.tick, duration: ppq, pitch: $0.pitch, velocity: 60)
                } : phrase)
            }
            drums.drums.sort { ($0.tick, $0.pad) < ($1.tick, $1.pad) }
            let patterns = [keys, drums, low, lead]
            patternsByPart.append(patterns)
            song.patterns.append(contentsOf: patterns)
        }
        var tick = 0
        for source in form.order {
            let length = form.parts[source].bars * barTicks
            let label = form.title(source)
            song.sections.append(Section(name: label, start: tick, length: length))
            for (track, pattern) in patternsByPart[source].enumerated() {
                song.tracks[track].clips.append(Clip(patternID: pattern.id, start: tick, length: length))
            }
            tick += length
        }
        // 65: the style's transitions first (`StyleForms`), then the groove's where none was chosen. From
        // the recipe alone (its style and profile), so a reopened recipe plays the same transitions.
        if StyleForms.enabled { StyleForms.addTransitions(&song, words: brief.style.title, profile: brief.styleProfile) }
        if grooves {
            GrooveLibrary.ensureTransitions(in: &song, feel: GrooveSpec.trackBuilder(brief, prompt: prompt).feel, seed: UInt64(brief.seed &+ brief.drumVariation))
        }
        try song.validate()
        return song
    }
}
