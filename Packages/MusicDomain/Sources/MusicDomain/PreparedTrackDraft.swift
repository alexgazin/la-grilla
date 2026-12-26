import Foundation

/// The exact project and instruments used by preview, save, and offline export.
public struct PreparedTrackDraft: Sendable {
    public let project: Project
    public let assets: [String: Data]
    public let samples: SampleLibrary
    public let loops: Bool

    public var bundle: PortableProjectBundle { PortableProjectBundle(project: project, assets: assets) }

    /// 84 · The draft with its levels (`AutoLevels`), so Listen plays, Create saves and an export writes the same mix. `samples`: the
    /// draft's own with the recorded instruments its tracks name.
    public func levelled(words: String, samples: SampleLibrary) async throws -> Self {
        guard let levels = try await AutoLevels.measure(project, words: words, samples: samples) else { return self }
        var song = project
        guard AutoLevels.apply(levels, measured: project, to: &song, revision: project.revision) else { return self }
        try song.validate()
        return Self(project: song, assets: assets, samples: self.samples, loops: loops)
    }

    public static func make(brief: TrackBrief, name: String, factoryDirectory: URL?, sourcePrompt: String = "") throws -> Self {
        try Task.checkCancellation()
        var project = try arrangedProject(brief: brief, name: name, sourcePrompt: sourcePrompt)
        // 64: a style written for a drum machine plays that machine's synthesized pads, which go
        // with the draft (a recorded kit is already on, in `arrangedProject`); never the built-in kit.
        var library = SampleLibrary()
        var files: [String: Data] = [:]
        if RecordedKits.enabled, RecordedKits.hasDrums(project), case .machine(let named) = RecordedKits.wish(for: brief, prompt: sourcePrompt) {
            let fallback = named ?? RecordedKits.sketchMachine(brief.style, feel: brief.hipHopFeel)
            for pad in try RecordedKits.addMachine(to: &project, fallback: fallback) {
                library.insert(try PreparedSampleBank(asset: pad.asset, data: pad.data))
                files[pad.asset.relativePath] = pad.data
            }
        }
        // 65: the guide vocal's choir pad goes with the draft.
        if brief.vocal == true, let pad = try? VocalTopline.choirPad(), project.tracks.contains(where: { $0.instrumentSample == pad.asset }) {
            library.insert(try PreparedSampleBank(asset: pad.asset, data: pad.data))
            files[pad.asset.relativePath] = pad.data
        }
        let assignments = brief.songForm.map { ExpressiveArrangement.instruments(form: $0, project: project) } ?? [:]
        let composedEnding = (brief.songForm?.arrangement ?? .groove) != .groove
        if composedEnding {
            guard !assignments.isEmpty else { throw SampleError.unavailable }
            project.hasComposedEnding = true
        }
        var loaded: [ArrangerTimbre: SampleAsset] = [:]
        for index in project.tracks.indices {
            guard let instrument = assignments[project.tracks[index].id] else { continue }
            try Task.checkCancellation()
            if loaded[instrument] == nil {
                let bytes = try instrument.sampleData(factoryDirectory: factoryDirectory)
                let asset = try SampleAsset(kind: .instrument, name: instrument.sampleName, bytes: bytes, ringsOut: instrument == .gong)
                library.insert(try PreparedSampleBank(asset: asset, data: bytes))
                files[asset.relativePath] = bytes
                loaded[instrument] = asset
            }
            project.tracks[index].instrumentSample = loaded[instrument]
            // 65: the arranger's own instrument plays; no stand-in synth stays behind it.
            project.tracks[index].synth = nil
            // 65 (T): where the catalog has a recording of it, the recording plays (the concert grand
            // for the old one-layer piano, the concert flute for the synthesized flutes, the recorded
            // gong) and the arranger's sample stays its fallback. Off under UI tests.
            if Build59Launch.current.genreInstruments, project.tracks[index].studioSound == nil, let id = instrument.recording,
               let entry = InstrumentCatalog.entry(id), entry.fits(project.tracks[index].role) {
                project.tracks[index].studioSound = entry.id
                project.tracks[index].instrumentRealism = true
            }
        }
        try Task.checkCancellation()
        AppMusic.record(&project, given: brief.given(in: project, prompt: sourcePrompt))
        try project.validate()
        return Self(project: project, assets: files, samples: library, loops: !composedEnding)
    }

    /// The notes and instruments of the draft a brief makes, before its sample banks load: the
    /// generator's score with the catalog instruments the description named. The builder's score
    /// picture (`ArrangementOverview.make(brief:)`) draws this project, so it shows what Listen
    /// plays and Create saves, the melody line added for a named instrument included.
    public static func arrangedProject(brief: TrackBrief, name: String, sourcePrompt: String = "") throws -> Project {
        var project = try brief.makeProject(name: name, sourcePrompt: sourcePrompt)
        // 61: the catalog instruments the description named, on the tracks that suit them
        // (`Project.setInstrument` / `setKit`: the domain names them, the app loads their banks).
        var wanted = brief.instruments
        // 84: a violin or a trumpet named alone is placed by the band (`StyleBand.lineup`): it leads.
        if let line = wanted?.chords, wanted?.melody == nil, MissingSounds.leads(line), line == InstrumentRequest.plan(sourcePrompt)?.chords { wanted?.chords = nil }
        // 65: with no beat and no groove, the tracks the description leaves alone play the genre's
        // recorded instruments (`InstrumentCatalog.defaults(for:)`: the upright bass under a handpan),
        // not the builder's synth presets.
        if let genre = brief.beatlessGenre {
            let picks = InstrumentCatalog.defaults(for: genre)
            var filled = wanted ?? BackingPlan.Instruments()
            filled.chords = filled.chords ?? picks.chords
            filled.bass = filled.bass ?? picks.bass
            filled.melody = filled.melody ?? picks.lead
            wanted = filled
        }
        // 65: the style the description names plays its band on the tracks it leaves alone (lo-fi:
        // Rhodes keys and an upright bass), and its lead on the lead the builder wrote; the drums
        // stay with the recorded kit below.
        let lineup = StyleBand.lineup(words: sourcePrompt, plan: wanted, project: project, lead: .existingTrack, profile: brief.styleProfile,
                                        variation: UInt64(brief.seed &- 1) &+ (brief.seed > 1 ? StyleHarmony.seed(sourcePrompt) : 0))
        var band = lineup.instruments
        band.drums = wanted?.drums
        var notes: [String] = []
        _ = ClaudeBacking.applyInstruments(band, to: &project, repairs: &notes)
        StyleBand.applySynths(lineup.synths, to: &project)
        // 84: "no bass", "only handpan": the bass line the builder wrote is left out, and with "only …" its lead plays the instrument named.
        if lineup.refusesBass {
            for id in project.tracks.indices.filter({ AudibleArrangement.part(of: $0, in: project) == .bass }).map({ project.tracks[$0].id }) { try? project.deleteTrack(id) }
        }
        if lineup.only || brief.beatlessGenre != nil, lineup.instruments.melody == nil, lineup.synths[.melody] == nil, let named = lineup.instruments.chords, InstrumentCatalog.entry(named)?.fits(.melody) == true {
            for index in project.tracks.indices where AudibleArrangement.part(of: index, in: project) == .lead && project.tracks[index].studioSound == nil { try? project.setInstrument(named, track: index) }
        }
        // 64: the drums play a recorded kit that suits the description, its beats fitted to the kit's
        // pads; here, so the picture draws the hits the saved draft plays.
        if RecordedKits.enabled, RecordedKits.hasDrums(project), case .kit(let id) = RecordedKits.wish(for: brief, prompt: sourcePrompt) {
            RecordedKits.apply(id, to: &project)
        }
        // 65: the parts lead into each other the style's way (`StyleForms`): a fill into the hook, a
        // riser out of a house intro.
        if StyleForms.enabled { StyleForms.addTransitions(&project, words: sourcePrompt + " " + brief.style.title) }
        // 65 · R: the texture of the style the description names (`Texture`): voicings, places in the
        // stereo field, the room, a bed, chorus octaves and the arc; the levels just below take the bed
        // too. A recipe without its words plays its genre's, or its sketch style's (hip-hop: boom bap).
        let genre = brief.beatlessGenre ?? BeatPreset.Genre(rawValue: brief.style.rawValue) ?? .boomBap
        let texture = sourcePrompt.isEmpty ? TextureSpec.preset(for: genre) : TextureSpec.preset(words: sourcePrompt)
        // 66: shaped by the brief's style profile (London jazz: modern jazz's quartal voicings, a hall).
        Texture.apply(brief.styleProfile?.textureSpec(texture, words: sourcePrompt) ?? texture, to: &project)
        // 66: an acoustic style plays no synths: its stand-ins give way to recorded instruments, before
        // the levels below.
        // 84: never a recording the description named or the style chose; its synth plays only until its pack arrives.
        if let style = brief.styleProfile {
            AudibleArrangement.voice(&project)
            style.finish(&project, tracks: Set(project.tracks.filter { InstrumentCatalog.entry($0.studioSound) == nil }.map(\.id)), words: sourcePrompt)
        }
        // 84: nor does a description that refuses them.
        if !InstrumentRequest.synthRefusal(sourcePrompt).isEmpty { AudibleArrangement.voice(&project); MusicStyleProfile.finishWithoutSynths(&project, words: sourcePrompt) }
        // 65: the bass and the lead are heard (a stand-in synth where nothing else plays) at the
        // generated-song levels.
        AudibleArrangement.finish(&project)
        // 67 · The drums played the way human drummers play the style (`LiveGroove`), not on the grid.
        // 84: a tabla, a tombak or a darbuka the words name plays its own cycles, not these steps.
        let byHand = HandDrums.play(in: &project, words: sourcePrompt, variation: Int(brief.seed &- 1) % 4, seed: UInt64(brief.seed) &+ StyleHarmony.seed(sourcePrompt))
        if byHand.patterns.isEmpty, let drummers = LiveGroove.style(words: sourcePrompt, genre: genre) {
            LiveGroove.perform(&project, style: drummers, seed: UInt64(brief.seed) &+ StyleHarmony.seed(sourcePrompt))
        }
        // 84: "no drums in the intro", "no kick" hold in a song form too.
        DrumWish.settle(&project, words: sourcePrompt)
        // 84: "only bass and drums" keeps its chords muted, as in the composer.
        let rhythmOnly = RhythmOnly(TrackBrief.asksOnlyGroove(sourcePrompt) ? "only drums and bass" : sourcePrompt)
        rhythmOnly.apply(to: &project, before: project, repairs: &notes)
        if rhythmOnly.muted.contains(.melody) {
            for id in project.tracks.filter({ $0.role == .melody && !SongEditParser.isBassName($0.name) }).map(\.id) { try? project.deleteTrack(id) }
        }
        DrumTouch.give(to: &project, words: sourcePrompt, genre: genre)   // 85
        // 65 · "Guide vocal (sketch voice)": a topline the guide singer sings in front of the band, on the
        // "oo" choir pad until its phrases are rendered (and in exports, which leave the guide singer out).
        if brief.vocal == true { VocalTopline.add(to: &project, seed: UInt64(brief.seed), sound: try? VocalTopline.choirPad().asset) }
        return project
    }
}

public extension ArrangerTimbre {
    /// 65 (T): the catalog recording that plays this timbre when the app has it (nil: the pad bed
    /// stays synthesized).
    var recording: String? {
        switch self {
        case .piano: "grand-steinway"
        case .flute, .bansuri: "concert-flute"
        case .gong: "tex-gong"
        case .ambientPad: nil
        }
    }

    var sampleName: String {
        switch self {
        case .piano: NSLocalizedString("Acoustic piano", comment: "Recorded instrument")
        case .flute: NSLocalizedString("Synth flute", comment: "Synthesized concert flute")
        case .bansuri: NSLocalizedString("Bansuri", comment: "Synthesized bamboo flute")
        case .gong: NSLocalizedString("Gong", comment: "Synthesized suspended gong")
        case .ambientPad: NSLocalizedString("Ambient pad", comment: "Sustained harmonic bed")
        }
    }

    func sampleData(factoryDirectory: URL?) throws -> Data {
        if self == .piano {
            guard let directory = factoryDirectory else { throw SampleError.unavailable }
            struct Manifest: Decodable { struct Record: Decodable { let sha256: String }; let piano: Record }
            let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
            let bytes = try Data(contentsOf: directory.appendingPathComponent("piano.lgpcm"), options: .mappedIfSafe)
            guard try AssetIntegrity.sha256(bytes) == manifest.piano.sha256 else { throw SampleError.invalid }
            return bytes
        }
        let rate = 32000
        let zones: [SamplePCM.Zone]
        switch self {
        case .flute, .bansuri:
            let pitches = self == .bansuri ? [52, 60, 67, 74, 81] : [60, 67, 74, 81, 88]
            zones = try pitches.map { try windZone(pitch: $0, rate: rate) }
        case .ambientPad: zones = try [45, 57, 69, 81].map { try padZone(pitch: $0, rate: rate) }
        case .gong: zones = [try gongZone(rate: rate)]
        case .piano: throw SampleError.invalid
        }
        return try SamplePCM(rate: rate, zones: zones).encode(kind: .instrument)
    }

    private func windZone(pitch: Int, rate: Int) throws -> SamplePCM.Zone {
        let bamboo = self == .bansuri
        let frequency = 440 * pow(2, Double(pitch - 69)/12)
        let cycles = frequency.rounded()
        let period = Int((cycles / frequency * Double(rate)).rounded())
        let length = period * 2
        var frames = [Int16]()
        frames.reserveCapacity(length)
        var noise = UInt32(pitch * 7)
        var air = 0.0
        // Store a repeatable, low-passed breath texture. Its attack is louder
        // and the brightness and vibrato settle before the sustain loop.
        var breath = [Double](repeating: 0, count: period)
        for frame in breath.indices {
            noise = noise &* 1664525 &+ 1013904223
            air = 0.72 * air + 0.28 * (2 * Double(noise) / Double(UInt32.max) - 1)
            breath[frame] = air
        }
        for frame in 0..<length {
            if frame.isMultiple(of: 4096) { try Task.checkCancellation() }
            let t = Double(frame)/Double(rate)
            let cycle = 2 * Double.pi * Double(frame) / Double(period)
            let breathDepth = bamboo ? 0.22 : 0.105
            let vibrato = sin(cycle * (bamboo ? 4 : 5)) * (bamboo ? 0.22 : 0.09)
            // Approach the center of the note with a brief bamboo pitch scoop.
            let scoop = bamboo ? 0.65 * exp(-16 * t) : 0
            let phase = cycle * cycles + vibrato * min(1, t*3) + scoop
            let second = (bamboo ? 0.13 : 0.22) * sin(2*phase)
            let third = (bamboo ? 0.22 : 0.07) * sin(3*phase)
            let tone = 0.79*sin(phase) + second + third
            let attack = 1 - exp(-t / (bamboo ? 0.064 : 0.035))
            let value = attack * (tone + breath[frame % period] * (breathDepth + 0.23 * exp(-21*t)))
            frames.append(Int16(clamping: Int((value * 14000).rounded())))
        }
        return .init(pitch: pitch, samples: frames, loopStart: period)
    }

    private func padZone(pitch: Int, rate: Int) throws -> SamplePCM.Zone {
        let frequency = 440 * pow(2, Double(pitch - 69)/12)
        let cycles = (2*frequency).rounded()
        let period = Int((cycles / frequency * Double(rate)).rounded())
        let length = 2 * period
        var frames = [Int16]()
        frames.reserveCapacity(length)
        for frame in 0..<length {
            if frame.isMultiple(of: 4096) { try Task.checkCancellation() }
            let phase = 2 * Double.pi * Double(frame) / Double(period)
            let carrier = cycles * phase
            let bloom = 0.67 + 0.33 * sin(phase)
            let fundamental = 0.53*sin(carrier + 0.22*sin(phase))
            let pair = 0.19*sin(carrier-phase+0.5) + 0.16*sin(carrier+phase-0.7)
            let sheen = bloom * (0.09*sin(2*carrier + phase) + 0.035*sin(3*carrier-phase))
            let attack = min(1, Double(frame) / (0.32*Double(rate)))
            let envelope = attack*attack*(3-2*attack)
            frames.append(Int16(clamping: Int(((fundamental+pair+sheen)*envelope*9200).rounded())))
        }
        return .init(pitch: pitch, samples: frames, loopStart: period)
    }

    private func gongZone(rate: Int) throws -> SamplePCM.Zone {
        // Inharmonic plate modes bloom at different rates, then decay at
        // different rates. The short bright strike disappears before the body.
        let modes: [(frequency: Double, amplitude: Double, decay: Double)] = [
            (118, 0.36, 1.03), (169.9, 0.24, 1.25), (239, 0.18, 1.52),
            (320.4, 0.16, 1.82), (478.2, 0.14, 2.06), (652.3, 0.08, 2.54),
            (884, 0.06, 3.4), (1281, 0.04, 4.7)
        ]
        let length = rate * 5
        var frames = [Int16]()
        frames.reserveCapacity(length)
        for frame in 0..<length {
            if frame.isMultiple(of: 4096) { try Task.checkCancellation() }
            let t = Double(frame) / Double(rate)
            let excursion = 0.64 * (1 - exp(-5*t))
            var metal = 0.0
            for mode in modes {
                metal += mode.amplitude * exp(-mode.decay*t) * sin(2 * .pi * mode.frequency * t + excursion)
            }
            let envelope = (1-exp(-39*t)) * min(1, Double(length-1-frame)/1024)
            frames.append(Int16(clamping: Int((metal*envelope*21000).rounded())))
        }
        return .init(pitch: 60, samples: frames)
    }
}
