import Foundation

// MARK: - 66 · The track builder plays a style profile

/// The track builder's bass and lead the way a `MusicStyleProfile` asks (its drums are a groove of
/// `GrooveLibrary` shaped by the profile, `MusicStyleProfile.groove(_:words:)`): a bowed bass in
/// long notes or a plucked ostinato; a lead in long tones. Deterministic per seed and bar, as the
/// grooves are.
extension GrooveArrangement {
    /// One bar of bass for a technique: arco and long tones a bowed whole note (root and fifth in the
    /// hook's second bars), pizzicato and picking a plucked ostinato (root, fifth, octave), stabs
    /// short syncopated notes; nil leaves the groove's own line.
    static func styledBass(_ chord: Chord, next: Chord, technique: MusicStyleProfile.Technique, density: MusicStyleProfile.Density, seed: UInt32,
                           bar: Int, lift: Bool, end: Int, at: Int) -> [NoteEvent]? {
        let root = 36 + (chord.slashBass ?? chord.root)
        let fifth = 36 + chord.root + (chord.effectiveIntervals.first(where: { (6...8).contains($0) }) ?? 7)
        let v = Int(seed % 3)
        func note(_ tick: Int, _ length: Int, _ pitch: Int, _ velocity: Int) -> NoteEvent? {
            guard tick < end else { return nil }
            return NoteEvent(tick: at + tick, duration: max(60, min(end - tick, length)), pitch: pitch, velocity: velocity)
        }
        switch technique {
        case .arco, .longTones:
            if lift && bar % 2 == 1 { return [note(0, 2 * ppq - 40, root, 86), note(2 * ppq, 2 * ppq - 40, fifth, 80)].compactMap { $0 } }
            return [note(0, barTicks - 40, root, 84)].compactMap { $0 }
        case .pizzicato, .picking:
            let figures = density == .sparse && !lift ? [[0, 1440], [0, 2880], [0, 1440]] : [[0, 1440, 2880], [0, 960, 1440, 2880], [0, 720, 1440, 2160, 2880]]
            let ticks = figures[v]
            let pitches = [root, fifth, root + 12, fifth, root]
            return ticks.enumerated().compactMap { i, tick in
                let following = i + 1 < ticks.count ? ticks[i + 1] : barTicks
                return note(tick, (following - tick) * 9 / 10, pitches[i % pitches.count], i == 0 ? 100 : 84 + (i + bar) % 8)
            }
        case .stabs:
            return [0, 1440, 2160].compactMap { note($0, ppq / 3, $0 == 0 ? root : fifth, 96) }
        case .brushes:
            return nil
        }
    }

    /// One bar of a lead in long tones: a chord tone held for most of the bar (two in the hook); a
    /// sparse profile rests every other bar of its first part.
    static func longTones(_ chord: Chord, seed: UInt32, bar: Int, lift: Bool, sparse: Bool, end: Int, at: Int) -> [NoteEvent] {
        if sparse && !lift && bar % 2 == 1 { return [] }
        let tones = Array(Set(chord.notes.map { 60 + ($0 % 12) })).sorted()
        guard !tones.isEmpty else { return [] }
        let start = Int(seed % UInt32(tones.count))
        let onsets = lift ? [0, 2 * ppq] : [ppq / 2]
        return onsets.enumerated().compactMap { i, tick in
            guard tick < end else { return nil }
            let pitch = tones[(start + bar + i * 2) % tones.count] + (lift && bar % 4 == 3 && i == 1 ? 12 : 0)
            let length = lift ? 2 * ppq - 80 : 3 * ppq
            return NoteEvent(tick: at + tick, duration: min(end - tick, length), pitch: pitch, velocity: i == 0 ? 76 : 70)
        }
    }
}

// MARK: - The profile's groove (`GrooveSpec`, `GrooveLibrary`)

extension MusicStyleProfile.Feel {
    /// The groove library's feel.
    public var groove: GrooveSpec.Feel {
        switch self {
        case .straight8: .straight8
        case .straight16: .straight16
        case .swing: .swing
        case .shuffle: .shuffle
        case .broken: .brokenBeat
        case .halfTime: .halfTime
        case .afro: .afro
        case .latin: .latin
        }
    }
}

extension MusicStyleProfile {
    /// The groove the profile plays on top of `base` (the groove library's reading of the same
    /// words). The feel is the one the words spell or Claude chose; otherwise the sub-family's own
    /// (London jazz straight or broken on a soft kit, never a swung ride or a boom-bap backbeat;
    /// minimalism a minimal beat; nordic jazz a brush ballad; neo-soul a laid-back pocket), keeping
    /// the base's feel when it already is one of those. Then the profile's kit family, density and
    /// energy. The role, the seed and the groove to avoid stay the base's.
    public func groove(_ base: GrooveSpec, words: String) -> GrooveSpec {
        var spec = base
        let spelled = Self.cues(words).feel
        let usual = subFamily.flatMap { Self.defaults($0, minimal: has(.minimal)).feel }
        if let chosen = spelled ?? (feel != usual ? feel : nil) {
            spec.feel = chosen.groove
        } else if let subFamily {
            let own: [GrooveSpec.Feel]? = switch subFamily {
            case .londonJazz: [.brokenBeat, .straight8, .straight16, .sparse]
            case .minimalism: [.sparse, .straight8]
            case .nordicJazz: [.brushesBallad, .sparse, .straight8]
            case .neoSoul: [.boomBap, .straight16, .halfTime]
            case .brokenBeat: [.brokenBeat]
            case .cinematic: [.halfTime, .straight8]
            case .spiritualJazz: nil
            }
            if let own, let first = own.first, !own.contains(base.feel) { spec.feel = first }
        }
        let jazzFamily = [.londonJazz, .nordicJazz, .spiritualJazz].contains(subFamily) || family == .jazz
        switch kit {
        case .brushes?: spec.kit = .brushes
        case .acoustic?: spec.kit = jazzFamily ? .jazzKit : .acoustic
        case .handPercussion?, .cajon?: spec.kit = .percussion
        case .lofi?: spec.kit = .breakbeat
        case .electronic?: spec.kit = spec.feel == .fourOnTheFloor ? .tr909 : spec.kitFamily.isMachine ? spec.kitFamily : .tr808
        case .orchestral?, .noKit?, nil: break
        }
        // An acoustic profile never plays a drum machine, nor jazz a boom-bap backbeat, unasked.
        if isAcoustic, kit != .electronic, spec.kitFamily.isMachine { spec.kit = jazzFamily ? .jazzKit : .acoustic }
        if jazzFamily, spelled == nil, spec.feel == .boomBap { spec.feel = .brokenBeat }
        switch density {
        case .sparse?: spec.density = min(spec.density, 0.3)
        case .dense?: spec.density = max(spec.density, 0.75)
        case .medium?, nil: break
        }
        // The energy leans the profile's way and keeps what the words said ("calm", "driving").
        let lean: Double = min(0.8, max(0.25, energy))
        if lean < 0.5 { spec.energy = min(spec.energy, lean) } else if lean > 0.5 { spec.energy = max(spec.energy, lean) }
        return spec
    }
}

// MARK: - The profile's texture (`TextureSpec`, `Texture`)

extension MusicStyleProfile {
    /// The texture preset of the sub-family (`TextureSpec.preset(style:)`).
    var textureStyle: String? {
        switch subFamily {
        case .londonJazz?, .nordicJazz?, .spiritualJazz?: "modern-jazz"
        case .minimalism?: "minimalism"
        case .cinematic?: "cinematic"
        case .neoSoul?: "rnb"
        case .brokenBeat?: "funk"
        case nil: nil
        }
    }

    /// The texture the profile plays, on top of `base` (the texture engine's preset for the same
    /// words). A sub-family plays its own preset, also where the engine's phrases read another one
    /// or none («современный акустический джаз, минимализм» is London jazz: quartal voicings in a
    /// hall, not minimalism's clusters). A space
    /// the words spell or Claude chose replaces the preset's. A hall keeps the engine's hall sends,
    /// because the hall returns about 7 dB less than the classic room; a plate plays the classic
    /// room for the same reason. An acoustic profile never gets the synth pad. A sparse one swells
    /// gently and doubles nothing; a dense or cinematic one swells strongly. Horns follow the lead's
    /// technique.
    public func textureSpec(_ base: TextureSpec, words: String) -> TextureSpec {
        var spec = textureStyle.flatMap(TextureSpec.preset(style:)) ?? base
        let usual = subFamily.map { Self.defaults($0, minimal: has(.minimal)).space }
        if let chosen = Self.cues(words).space ?? (space != usual ? space : nil) {
            switch chosen {
            case .dry: spec.space = .dry; spec.send = min(spec.send, 0.1)
            case .room: spec.space = .room
            case .hall: spec.space = .hall; spec.send = max(spec.send, 0.26)
            case .plate: spec.space = .room; spec.send = max(spec.send, 0.22)
            }
        }
        // 84: an acoustic song gets no held layer (one that is only "live" keeps the style's, on strings).
        if isAcoustic, spec.bed == .pad { spec.bed = has(.acoustic) ? .none : .strings }
        if isElectronic, spec.bed == .strings || spec.bed == .organ { spec.bed = .pad }
        switch density {
        case .sparse?:
            if spec.arc == .strong { spec.arc = .gentle }
            spec.chorusDoubling = false
            spec.hornVoices = min(spec.hornVoices, 2)
        case .dense?: spec.arc = .strong
        case .medium?, nil: break
        }
        if has(.cinematic) { spec.arc = .strong }
        switch technique(for: .lead) {
        case .stabs?: spec.horns = .stabs
        case .longTones?, .arco?: spec.horns = .longTones; spec.legato = true
        case .pizzicato?: spec.legato = false
        default: break
        }
        if technique(for: .bass) == .arco { spec.legato = true }
        return spec.reading(words)
    }
}

// MARK: - The profile's form (`StyleForms`)

extension MusicStyleProfile {
    /// The sub-family's own forms: London and Nordic jazz grow out of an ostinato as British jazz
    /// does, minimalism adds one layer at a time; the others take their family's forms.
    public var formSub: StyleForms.Sub? {
        switch subFamily {
        case .londonJazz?, .nordicJazz?: .britishJazz
        case .minimalism?: .minimalism
        case .spiritualJazz?, .brokenBeat?, .neoSoul?, .cinematic?, nil: nil
        }
    }

    /// A form's energy (0 calm … 1 driving, `StyleForms.energy(for:)`), leaning toward the profile's:
    /// a sparse, minimal or slow one keeps a single peak, a dense or cinematic one drives.
    public func formEnergy(_ words: Double) -> Double {
        let styled: Double = energy
        if styled < 0.4 { return min(words, max(0.2, styled)) }
        if styled > 0.6 { return max(words, min(0.8, styled)) }
        return words
    }

    /// A form's density (0 sparse … 1 busy, `StyleForms.density(for:)`): a sparse profile thins it,
    /// a dense one fills it; a medium one leaves the words' reading.
    public func formDensity(_ words: Double) -> Double {
        switch density {
        case .sparse?: min(words, 0.2)
        case .dense?: max(words, 0.8)
        case .medium?, nil: words
        }
    }
}
